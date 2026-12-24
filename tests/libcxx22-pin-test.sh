#!/bin/sh
# platform: host-agnostic
# libcxx22, the C++ runtime libnode shares with its embedders, comes from the clang-22 release the
# clang22 pin names; the pkg requires it at its floor, and the 10.9 guest installs it before node.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
fail() { echo "FAIL: $*"; exit 1; }

pin="$(tr -d ' \t\r\n' < "$root/components/clang22/version")"
got="$(sh "$root/build/libcxx22.sh" --version)" || fail "build/libcxx22.sh --version failed"
[ "$got" = "$pin" ] || fail "libcxx22's version must be the clang22 pin $pin, not $got -- they ship in one clang-22 release"

floor_file="$root/components/libcxx22/floor"
[ -f "$floor_file" ] || fail "no components/libcxx22/floor"
[ "$(grep -c . "$floor_file")" -eq 1 ] || fail "components/libcxx22/floor must be one line"
grep -Eq '^22\.[0-9]+\.[0-9]+-mavericks\.[0-9]+$' "$floor_file" \
  || fail "components/libcxx22/floor must be a clang-22 release version, got '$(cat "$floor_file")'"

grep -q -- '--requires "libcxx22>=$(tr -d '"'"' \\t\\r\\n'"'"' < "$MAVERICKS_ROOT/components/libcxx22/floor")"' "$root/build/package.sh" \
  || fail "build/package.sh must pass stage_product.sh --requires libcxx22>=<components/libcxx22/floor>"

grep -q 'libcxx22@' "$root/tests/vm/fetch-test-python.sh" \
  || fail "the guest's install plan (tests/vm/fetch-test-python.sh) must install libcxx22 before node"

echo "PASS: libcxx22-pin"
