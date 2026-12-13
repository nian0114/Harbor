# Sourced by the build and signing scripts with root set to the checkout.
tools=$(bash "$root/scripts/bootstrap-windows-agent.sh")
version=$(sed -n "s/^    version: '\\([0-9.]*\\)',/\\1/p" "$root/meson.build")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2

resource() {
    "$tools/bin/x86_64-w64-mingw32-windres" -O coff \
        "-DHB_FILE_VERSION=${version//./,},0" "-DHB_VERSION=$version" "-DHB_PRODUCT=$1" \
        "$root/windows/version.rc" -o "$2"
}

# Compare the VERSIONINFO payload only. The linker relocates the resource RVA.
version_payload() {
    "$tools/bin/llvm-readobj" --coff-resources "$1" | awk '
        /^  Type: / { version = ($2 == "VERSIONINFO") }
        version && /Data \($/ { payload=1; count++; next }
        payload && /^ *\)$/ { payload=0; next }
        payload { print; lines++ }
        END { if (count != 1 || !lines || payload) exit 1 }
    '
}

check_windows_versions() {
    local dir=$1 work=$2 name
    for name in HarborAgent HarborProbe HarborHelper; do
        resource "$name" "$work/reference.o"
        version_payload "$work/reference.o" > "$work/expected"
        version_payload "$dir/$name.exe" > "$work/actual"
        if ! cmp -s "$work/expected" "$work/actual"; then
            echo "Expected $name $version in $dir/$name.exe" >&2
            exit 1
        fi
    done
}
