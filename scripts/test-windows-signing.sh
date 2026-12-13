#!/bin/bash
# Run after build-windows-agent.sh. No production certificate is used.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
testdir=$(mktemp -d "$root/.cache/sign-test.XXXXXXXX")
trap 'rm -r "$testdir"' EXIT
src="$testdir/.cache/windows-agent"
mkdir -p "$src" "$testdir/scripts"
cp "$root/scripts/sign-windows.sh" "$testdir/scripts/"
for file in HarborAgent.exe HarborHelper.exe HarborProbe.exe SHA256SUMS; do
    cp "$root/.cache/windows-agent/$file" "$src/"
done
cd "$testdir"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=Harbor offline test" \
    -keyout key.pem -out test.pem
sign() {
    bash scripts/sign-windows.sh signed test.pem key.pem test.pem
}
expect_rejected() {
    if sign || [[ -e signed ]]; then
        echo "Unexpected publication of an incomplete or changed build" >&2
        exit 1
    fi
}
sed -i.bak '/HarborAgent.exe/d' "$src/SHA256SUMS"
expect_rejected
mv "$src/SHA256SUMS.bak" "$src/SHA256SUMS"
mv "$src/HarborAgent.exe" "$src/original"
cp "$src/HarborProbe.exe" "$src/HarborAgent.exe"
expect_rejected
mv "$src/original" "$src/HarborAgent.exe"
sign
cd signed
shasum -a 256 -c SHA256SUMS
for file in HarborAgent.exe HarborHelper.exe HarborProbe.exe; do
    "${OSSLSIGNCODE:-osslsigncode}" verify -CAfile ../test.pem -in "$file"
done
