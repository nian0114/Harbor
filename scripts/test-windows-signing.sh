#!/bin/bash
# Run after build-windows-agent.sh. No production certificate is used.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
testdir=$(mktemp -d "$root/.cache/sign-test.XXXXXXXX")
trap 'rm -r "$testdir"' EXIT
src="$testdir/.cache/windows-agent"
mkdir -p "$src" "$testdir/scripts"
cp "$root/scripts/"{sign-windows,bootstrap-windows-agent,windows-version}.sh "$testdir/scripts/"
cp "$root/meson.build" "$testdir/"
ln -s "$root/windows" "$testdir/windows"
ln -s "$root/.cache/windows-tools" "$testdir/.cache/windows-tools"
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
mv "$src/SHA256SUMS" "$src/original-sums"
(
    cd "$src"
    shasum -a 256 HarborAgent.exe HarborProbe.exe HarborHelper.exe > SHA256SUMS
)
expect_rejected
mv "$src/original-sums" "$src/SHA256SUMS"
mv "$src/original" "$src/HarborAgent.exe"
sed -i.bak "s/^    version: .*/    version: '65535.0.1',/" meson.build
expect_rejected
mv meson.build.bak meson.build
sign
cd signed
shasum -a 256 -c SHA256SUMS
for file in HarborAgent.exe HarborHelper.exe HarborProbe.exe; do
    "${OSSLSIGNCODE:-osslsigncode}" verify -CAfile ../test.pem -in "$file"
done
