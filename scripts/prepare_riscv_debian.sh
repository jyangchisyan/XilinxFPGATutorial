#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
dir="$root/build/riscv/v3.9.0"
mkdir -p "$dir"
cd "$dir"
base=https://github.com/eugene-tarassov/vivado-risc-v/releases/download/v3.9.0
stage=$(mktemp -d .download.XXXXXX)
trap 'rm -rf "$stage"' EXIT
while read -r digest name; do
    if ! echo "$digest  $name" | sha256sum --check --status; then
        curl -fL --retry 2 "$base/$name" -o "$stage/$name"
        (cd "$stage" && echo "$digest  $name" | sha256sum -c -)
        mv "$stage/$name" "$dir/$name"
    fi
done <<'ASSETS'
e15aed8728f3782a2bc5827e84d8fe3682b36b5805b08ef3c5713376c9f15415 riscv-nexys-a7-100t.bit
1a036218a21f5547806f969c849ab2c8915dfb98606ca268f2006c182ec296a3 debian-riscv64.sd.img.gz
ASSETS
echo "Verified release files in $dir"
