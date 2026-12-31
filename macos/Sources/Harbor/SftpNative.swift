import Foundation

enum SftpNative {
    struct Peer {
        let host, user, key: String
        let port: Int

        init?(_ fields: String, port: Int) {
            let parts = fields.components(separatedBy: "\n")
            guard parts.count == 3, (1...65535).contains(port),
                  parts[0].range(of: #"^[a-zA-Z0-9_:][a-zA-Z0-9_.:-]*$"#, options: .regularExpression) != nil,
                  parts[1].range(of: #"^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$"#, options: .regularExpression) != nil,
                  let blob = Data(base64Encoded: parts[2]), blob.count > 4 else { return nil }
            let length = blob.prefix(4).reduce(0) { $0 * 256 + Int($1) }
            guard length > 0, length < blob.count - 4,
                  let algorithm = String(data: blob[4..<(4+length)], encoding: .ascii),
                  ["ssh-ed25519","ssh-rsa","ecdsa-sha2-nistp256","ecdsa-sha2-nistp384","ecdsa-sha2-nistp521"].contains(algorithm) else { return nil }
            host = parts[0].contains(":") ? "[\(parts[0])]" : parts[0]
            user = parts[1]
            key = "harbor-peer \(algorithm) \(parts[2])"
            self.port = port
        }
    }

    // OpenSSH batch commands have their own quoting and glob syntax.
    static func supported(_ path: String) -> Bool {
        path.hasPrefix("/") && path.utf8.count <= 1024 &&
        !path.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || "\"'\\*?[]{}".unicodeScalars.contains($0) }
    }

    static let script = ##"""
set -eu
set -o pipefail
export LC_ALL=C
umask 077
readline() { IFS= read -r "$1"; }
readline role
readline src
readline dst
readline token
readline policy
readline directory
stage="${dst%/*}/.harbor-$token"
scratch=
child=
owned=
cleanup() {
    if [[ -n $child ]]; then kill "$child" 2>/dev/null || :; wait "$child" || :; fi
    if [[ -n $scratch ]]; then rm -rf -- "$scratch"; fi
    if [[ -n $owned ]]; then rm -rf -- "$stage"; fi
}
trap cleanup EXIT
trap 'exit 2' HUP INT TERM
unsupported() {
    echo '{"type":"error","code":"unsupported","started":false,"committing":false}'
    exit 2
}
# EOF or another control line cancels the transfer.
tick() {
    local rc=0
    IFS= read -r -t 0.25 _ || rc=$?
    (( rc > 128 )) || exit 2
}
run() {
    "$@" </dev/null &
    child=$!
    while kill -0 "$child" 2>/dev/null; do tick; done
    local rc=0
    wait "$child" || rc=$?
    child=
    return "$rc"
}
(( BASH_VERSINFO[0] >= 4 )) || unsupported
for cmd in stat sha256sum mktemp; do command -v "$cmd" >/dev/null || unsupported; done
stat -c %s / >/dev/null 2>&1 || unsupported
scratch=$(mktemp -d /tmp/harbor-sftp.XXXXXXXX)
if [[ $directory == 1 ]]; then
    find . -maxdepth 0 -printf '' >/dev/null 2>&1 || unsupported
    sort -z </dev/null >/dev/null 2>&1 || unsupported
fi
# Include empty directories, relative names and file digests in a stable order.
manifest() {
    if [[ $directory == 1 ]]; then
        cd -- "$1"
        find . -type d -print0 | sort -z > "$scratch/dirs"
        find . -type f -print0 | sort -z > "$scratch/files"
        { cat "$scratch/dirs"; xargs -0 -r sha256sum -z < "$scratch/files"; } | sha256sum > "$scratch/hash"
        find . -type f -printf '%s\n' | awk '{s+=$1} END {printf "%.0f %d\n",s,NR}' > "$scratch/count"
    else
        sha256sum < "$1" > "$scratch/hash"
        stat -c '%s 1' -- "$1" > "$scratch/count"
    fi
}
if [[ $role == send ]]; then
    readline host
    readline user
    readline port
    readline key
    command -v sftp >/dev/null || unsupported
    [[ ! -L $src ]] || unsupported
    if [[ $directory == 1 ]]; then
        [[ -d $src ]] || unsupported
        find "$src" ! -type f ! -type d -print -quit > "$scratch/special" || unsupported
        [[ ! -s $scratch/special ]] || unsupported
    else
        [[ -f $src ]] || unsupported
    fi
    printf '%s\n' "$key" > "$scratch/hosts"
    opts=(-F /dev/null -oBatchMode=yes -oForwardAgent=no -oIdentityAgent=none
          -oStrictHostKeyChecking=yes -oHostKeyAlias=harbor-peer -oUpdateHostKeys=no
          -oGlobalKnownHostsFile=/dev/null -oUserKnownHostsFile="$scratch/hosts"
          -oConnectTimeout=5 -oServerAliveInterval=15 -oServerAliveCountMax=3
          -oPreferredAuthentications=publickey -P "$port")
    if ! run sftp "${opts[@]}" -b /dev/null "$user@$host" > /dev/null 2>"$scratch/log"; then
        if grep -Ei 'host key verification failed|identification has changed|offending .*key' "$scratch/log" >/dev/null; then
            echo '{"type":"error","code":"authentication_failed","started":false,"committing":false}'
            exit 2
        fi
        unsupported
    fi
    echo '{"type":"started"}'
    run manifest "$src"
    read -r hash _ < "$scratch/hash"
    read -r size files < "$scratch/count"
    flags=-p
    if [[ $directory == 1 ]]; then flags=-pR; fi
    printf 'put %s "%s" "%s/data"\nmkdir "%s/ok-%s"\n' "$flags" "$src" "$stage" "$stage" "$hash" > "$scratch/batch"
    run sftp "${opts[@]}" -b "$scratch/batch" "$user@$host" >/dev/null 2>/dev/null
else
    mv --version >/dev/null 2>&1 || unsupported
    if [[ $directory == 1 && ( -e $dst || -L $dst ) ]]; then unsupported; fi
    mkdir -- "$stage" || unsupported
    owned=1
    echo '{"type":"native_ready"}'
    while :; do
        tick
        markers=("$stage"/ok-*)
        if [[ -d ${markers[0]} ]]; then break; fi
        if [[ $directory == 0 && -f $stage/data ]]; then
            size=$(stat -c %s -- "$stage/data")
            printf '{"type":"progress","done":%s,"total":0,"files":0}\n' "$size"
        fi
    done
    echo '{"type":"verifying"}'
    run manifest "$stage/data"
    read -r hash _ < "$scratch/hash"
    read -r size files < "$scratch/count"
    if [[ ! -d $stage/ok-$hash ]]; then
        echo '{"type":"error","code":"checksum_mismatch","started":true,"committing":false}'
        exit 2
    fi
    echo '{"type":"committing"}'
    skipped=false
    if [[ $directory == 1 ]]; then
        mv -nT -- "$stage/data" "$dst"
        [[ ! -e $stage/data ]]
    elif [[ $policy == 0 ]]; then
        mv -T -- "$stage/data" "$dst"
    elif ! ln -T -- "$stage/data" "$dst"; then
        [[ $policy == 1 && ( -e $dst || -L $dst ) ]]
        skipped=true
    fi
    printf '{"type":"native_done","done":%s,"files":%s,"skipped":%s}\n' "$size" "$files" "$skipped"
    exit 0
fi
printf '{"type":"native_done","done":%s,"files":%s,"skipped":false}\n' "$size" "$files"
"""##

    static let command = "command -v bash >/dev/null || { echo '{\"type\":\"error\",\"code\":\"unsupported\",\"started\":false,\"committing\":false}'; exit 127; }; exec bash -c '" + script.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}
