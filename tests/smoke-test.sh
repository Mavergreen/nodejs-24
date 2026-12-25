#!/bin/sh
# platform: macOS-only -- exercises the Darwin build, package, or target executable.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
. "$here/lib/x86_64.sh"
V="$(tr -d '[:space:]' < "$root/UPSTREAM_VERSION")"
paths="$(sh "$root/build/paths.sh")"
BIN="$(printf '%s\n' "$paths" | sed -n 's/^SRC=//p')/out/Release/node"
[ -x "$BIN" ] || { echo "not built ($BIN) -- skipping"; exit 77; }
x86_64_or_skip
# spec: INGREDIENTS.md "libnode" -- node finds libnode by its absolute rpath into the installed prefix, so
#       a build tree's node is pointed at the libnode beside it
DYLD_LIBRARY_PATH="${BIN%/*}"; export DYLD_LIBRARY_PATH
got="$("$BIN" --version 2>/dev/null || true)"
[ "$got" = "v$V" ] || { echo "FAIL: smoke: expected v$V, got '$got'"; exit 1; }
echo "PASS: smoke"
