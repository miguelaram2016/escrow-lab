#!/usr/bin/env bash
# Install the pinned Foundry release into tools/foundry (project-local; nothing global is touched).
# The archive's SHA-256 is checked against the digest GitHub published for release v1.10.1 BEFORE extraction.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=v1.10.1
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)  A=linux_amd64;  EXT=tar.gz; SHA=577ba5548f74748c7e75bd324a98084b8812b1a34001b5c9527c832975ad06bc;;
  Linux-aarch64) A=linux_arm64;  EXT=tar.gz; SHA=a040ac0f6ec0953ede57a7a130d46b43f185a5167feb69856e37ef03710b230d;;
  Darwin-arm64)  A=darwin_arm64; EXT=tar.gz; SHA=c9b7a341c64bc707d61b020f22370060640a904c6e84324881b3f9fb434b9f88;;
  Darwin-x86_64) A=darwin_amd64; EXT=tar.gz; SHA=5d03bb4789491171a6ad67db8283cc613cbff5710dceb1a973c2fc62a82422b7;;
  MINGW*|MSYS*|CYGWIN*) A=win32_amd64; EXT=zip; SHA=997c006ff3ba51f685886c1cb4d4a81eae3643b531ede0a1b84b312507f46d8e;;
  *) echo "Unsupported platform $(uname -sm)" >&2; exit 1;;
esac
FILE="foundry_${VER}_${A}.${EXT}"
mkdir -p tools/foundry
curl -fsSL "https://github.com/foundry-rs/foundry/releases/download/${VER}/${FILE}" -o "tools/${FILE}"
GOT=$(sha256sum "tools/${FILE}" | cut -d' ' -f1)
[ "$GOT" = "$SHA" ] || { echo "SHA-256 mismatch for ${FILE}: got $GOT, want $SHA" >&2; rm -f "tools/${FILE}"; exit 1; }
if [ "$EXT" = zip ]; then python3 -c 'import sys,zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "tools/${FILE}" tools/foundry
else tar -xzf "tools/${FILE}" -C tools/foundry; fi
tools/foundry/forge --version | head -1
