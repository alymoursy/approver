#!/bin/sh
# Makes ~/Downloads/Approver.zip to send to someone: the committed files plus a ready-built app
# (Apple Silicon and Intel, macOS 14+), so their Mac doesn't need a working Swift compiler.
# No git history, logins or settings go in. Commit first: uncommitted changes are left out.
set -e
cd "$(dirname "$0")"
OUT="${1:-$HOME/Downloads/Approver.zip}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/Approver"
git archive HEAD | tar -x -C "$WORK/Approver"
for arch in arm64 x86_64; do
  git show HEAD:Approver.swift > "$WORK/Approver.swift"
  swiftc -O -parse-as-library -target "$arch-apple-macos14.0" -o "$WORK/Approver-$arch" "$WORK/Approver.swift"
done
lipo -create -output "$WORK/Approver/Approver.prebuilt" "$WORK/Approver-arm64" "$WORK/Approver-x86_64"

rm -f "$OUT"
ditto -c -k --keepParent "$WORK/Approver" "$OUT"
echo "Made $OUT"
