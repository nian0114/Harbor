#!/bin/bash
# Usage: bash scripts/sign-windows.sh output-directory cert-chain.pem key.pem ca.pem
set -euo pipefail
[[ $# == 4 ]] || { echo "Expected output directory, certificate, key, CA bundle" >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/.cache/windows-agent"
dest=$1
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo "Choose a new output directory" >&2; exit 2; }
tool=${OSSLSIGNCODE:-osslsigncode}
stage=$(mktemp -d "$(dirname "$dest")/.harbor-sign.XXXXXXXX")
trap 'if [[ -d "$stage" ]]; then rm -r "$stage"; fi' EXIT
apps=(HarborAgent.exe HarborProbe.exe HarborHelper.exe)
mkdir "$stage/input" "$stage/signed"
for file in "${apps[@]}"; do
    cp "$src/$file" "$stage/input/$file"
done
(
    cd "$stage/input"
    shasum -a 256 "${apps[@]}" > SHA256SUMS
    cmp SHA256SUMS "$src/SHA256SUMS"
)
source "$root/scripts/windows-version.sh"
check_windows_versions "$stage/input" "$stage"
for file in "${apps[@]}"; do
    app=${file%.exe}
    "$tool" sign -h sha256 -certs "$2" -key "$3" -n "$app" \
        -in "$stage/input/$file" -out "$stage/signed/$file"
    "$tool" verify -CAfile "$4" -in "$stage/signed/$file"
done
(
    cd "$stage/signed"
    shasum -a 256 "${apps[@]}" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
mv "$stage/signed" "$dest"
