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
(cd "$src" && shasum -a 256 -c SHA256SUMS)
for app in HarborAgent HarborHelper HarborProbe; do
    "$tool" sign -h sha256 -certs "$2" -key "$3" -n "$app" \
        -in "$src/$app.exe" -out "$stage/$app.exe"
    "$tool" verify -CAfile "$4" -in "$stage/$app.exe"
done
(cd "$stage" && shasum -a 256 HarborAgent.exe HarborProbe.exe HarborHelper.exe > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
mv "$stage" "$dest"
