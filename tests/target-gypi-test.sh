#!/bin/sh
# platform: host-agnostic
# What build.sh puts into common.gypi for gyp's TARGET toolset (dry; no compiler): the 10.9 polyfills and
# absolute rpaths into the prefixes openssl35 and libcxx22 install at for every target image, node's own
# lib for every executable, and, for the shared library alone, libnode's Mach-O versions and its list of
# back-fills to hide (build/unexported-symbols.sh). Every target image
# links libcxx22's libc++.1.dylib through clang22's ld64.lld itself, so portable-ld's hidden libc++.a never
# goes in. A cross build's host toolset gets none of it.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
fail() { echo "FAIL: $*"; exit 1; }
paths="$(sh "$root/build/paths.sh")"
PREFIX="$(printf '%s\n' "$paths" | sed -n 's/^PREFIX=//p')"
V="$(printf '%s\n' "$paths" | sed -n 's/^NODE_VERSION=//p')"
W="$(printf '%s\n' "$paths" | sed -n 's/^NODE_WORK=//p')"
out="$(sh "$root/build/build.sh" target-gypi /x/polyfills.o 137 /tc)" || fail "build.sh target-gypi failed"
has() { printf '%s\n' "$out" | grep -qF -- "$1" || fail "target-gypi lacks $1 -- got: $out"; }
has "'_toolset==\"target\"'"
has "'/x/polyfills.o'"
for r in /usr/local/mavergreen/openssl35/lib /usr/local/mavergreen/libcxx22/lib; do
  has "'-Wl,-rpath,$r'"
done
has "'--ld-path=/tc/bin/ld64.lld'"
has "'/usr/local/mavergreen/libcxx22/lib/libc++.1.dylib'"
has "[ '_type==\"executable\"', { 'libraries': [ '-Wl,-rpath,$PREFIX/lib' ] } ]"
has "'_type==\"shared_library\"'"
has "'-Wl,-current_version,$V'"
has "'-Wl,-compatibility_version,137.0.0'"
has "'-Wl,-unexported_symbols_list,$W/libnode.unexported'"
printf '%s\n' "$out" | grep -q 'loader_path' && fail "target-gypi must add no @loader_path rpath"
echo "PASS: target-gypi"
