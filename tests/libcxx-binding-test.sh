#!/bin/sh
# platform: host-agnostic
# Every target image shares libcxx22's libc++ and carries none of its own: node's embedding API passes
# std:: objects to the embedder, and two copies of libc++'s state (error categories, locale ids, type info)
# in one process make an error_code from one image unequal to an errc from another. One libc++abi per
# process, the system's: libcxx22's libc++.1.dylib re-exports /usr/lib/libc++abi.dylib. And libnode binds
# nothing the libcxx22 at components/libcxx22/floor lacks, since the pkg requires no newer.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
MAVERICKS_ROOT="$root"; export MAVERICKS_ROOT
. "$root/build/msc.sh"
fail() { echo "FAIL: $*"; exit 1; }
SRC="$(sh "$root/build/paths.sh" | sed -n 's/^SRC=//p')"
R="$SRC/out/Release"
[ -x "$R/node" ] || { echo "not built ($R/node) -- skipping"; exit 77; }
# platform: the 10.9 guest's test bundle links out/Release/node to the installed node and ships no build tree.
[ ! -L "$R/node" ] || { echo "$R/node is a link to an installed node, not a build -- skipping"; exit 77; }
CL="$(sh "$root/build/fetch-clang22.sh")"
NM="$CL/bin/llvm-nm"; OTOOL="$CL/bin/llvm-otool"
x="$(mktemp -d "${TMPDIR:-/tmp}/libcxx-binding-test.XXXXXX")"; trap 'rm -rf "$x"' EXIT

"$NM" -g --defined-only --no-weak "$CL/lib/libc++.a" 2>/dev/null | awk 'NF >= 3 {print $3}' | LC_ALL=C sort -u > "$x/libcxx-a"
for a in "$CL"/lib/librecaulk*.a; do "$NM" -g --defined-only "$a" 2>/dev/null; done \
  | awk 'NF >= 3 {print $3}' | LC_ALL=C sort -u > "$x/backfills"
[ -s "$x/libcxx-a" ] || fail "read no external definitions from $CL/lib/libc++.a"

set -- "$R"/libnode.*.dylib
[ -f "$1" ] || fail "no libnode in $R"
lib="$1"
bad=0
for img in "$lib" "$R/node" "$R/cctest" "$R/embedtest"; do
  n="${img##*/}"
  "$OTOOL" -L "$img" | grep -q '^[[:space:]]*@rpath/libc++\.1\.dylib ' || { echo "  $n does not load @rpath/libc++.1.dylib"; bad=1; }
  "$OTOOL" -L "$img" | grep -q '/usr/lib/libc++\.1\.dylib' && { echo "  $n names the OS's /usr/lib/libc++.1.dylib"; bad=1; }
  "$NM" -g --defined-only --no-weak "$img" | awk 'NF >= 3 {print $3}' | LC_ALL=C sort -u > "$x/def"
  dup="$(LC_ALL=C comm -12 "$x/libcxx-a" "$x/def" | sed -n 1,5p)"
  [ -z "$dup" ] || { echo "  $n defines clang22's libc++.a symbols (a hidden copy got in): $(echo $dup)"; bad=1; }
  # spec: libc++abi machinery an image defines is a second C++ runtime. Recaulk's back-fills (clang22's
  #       librecaulk*.a) are the exception: tests/exports-test.sh keeps them out of libnode's exports.
  "$NM" -gU "$img" | awk '{print $NF}' | grep -E '^(___cxa_|__ZTVN10__cxxabiv1|___gxx_personality)' \
    | LC_ALL=C sort -u | LC_ALL=C comm -23 - "$x/backfills" > "$x/abi" || true
  [ ! -s "$x/abi" ] || { echo "  $n defines C++ ABI machinery: $(sed -n 1,3p "$x/abi" | xargs)"; bad=1; }
  # platform: __cxa_atexit and __cxa_finalize are libSystem's on macOS, not libc++abi's
  "$NM" -m "$img" | awk '/\(undefined\)/ && ($0 ~ /___cxa_|__cxxabiv1|___gxx_personality_v0/) {
      lib=$NF; gsub(/[()]/, "", lib); sym=$(NF-2)
      if (lib == "libSystem" && (sym == "___cxa_atexit" || sym == "___cxa_finalize")) next
      if (lib != "libc++" && lib != "libc++abi") print sym " " $NF }' | LC_ALL=C sort \
    | awk 'NR == FNR {bf[$1] = 1; next} !($1 in bf)' "$x/backfills" - > "$x/bind"
  [ ! -s "$x/bind" ] || { echo "  $n binds C++ ABI symbols outside libc++/libc++abi: $(sed -n 1,3p "$x/bind" | xargs)"; bad=1; }
done
[ "$bad" -eq 0 ] || fail "target images must share libcxx22's libc++ and the system's libc++abi (above)"

floor="$(tr -d ' \t\r\n' < "$root/components/libcxx22/floor")"
sh "$SHIPYARD/fetch_product_pkg.sh" libcxx22 "$floor" "$x/floor" >/dev/null \
  || fail "cannot fetch libcxx22 $floor (components/libcxx22/floor) to check what libnode binds"
set -- $(find "$x/floor" -name libc++.1.dylib -type f)
[ -n "${1:-}" ] || fail "libcxx22 $floor has no libc++.1.dylib"
"$NM" -gU "$1" | awk '{print $NF}' | LC_ALL=C sort -u > "$x/floor-exports"
# The ABI symbols libc++.1 re-exports from libc++abi bind to libc++ too; only libc++'s own must be there.
"$NM" -m "$lib" | awk '/\(undefined\)/ && / \(from libc\+\+\)$/ {print $(NF-2)}' | grep -vE '^(___cxa_|__ZTVN10__cxxabiv1|__ZTIN10__cxxabiv1|___gxx_personality)' | LC_ALL=C sort -u > "$x/wants"
miss="$(LC_ALL=C comm -23 "$x/wants" "$x/floor-exports" | sed -n 1,5p)"
[ -z "$miss" ] || fail "libnode binds libc++ symbols libcxx22 $floor lacks -- raise components/libcxx22/floor: $(echo $miss)"
echo "PASS: libcxx-binding"
