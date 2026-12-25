#!/bin/sh
# platform: host-agnostic
# libnode exports Node's surface and nothing of Recaulk's or the polyfills' back-fills: an embedder that links
# its own librecaulk must never bind a 10.9 back-fill to libnode's copy. And nothing the last published bin/node
# exported (native addons bind to those) goes missing, and every export that is new is Node's own.
# spec: cannot-verify fails -- no gh, no token or no readable release is a FAIL naming the cause.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
MAVERICKS_ROOT="$root"; export MAVERICKS_ROOT
. "$root/build/msc.sh"
fail() { echo "FAIL: $*"; exit 1; }
paths="$(sh "$root/build/paths.sh")"
SRC="$(printf '%s\n' "$paths" | sed -n 's/^SRC=//p')"
NODE_WORK="$(printf '%s\n' "$paths" | sed -n 's/^NODE_WORK=//p')"
R="$SRC/out/Release"
[ -x "$R/node" ] || { echo "not built ($R/node) -- skipping"; exit 77; }
# platform: the 10.9 guest's test bundle links out/Release/node to the installed node and ships no build tree.
[ ! -L "$R/node" ] || { echo "$R/node is a link to an installed node, not a build -- skipping"; exit 77; }
CL="$(sh "$root/build/fetch-clang22.sh")"
NM="$CL/bin/llvm-nm"
x="$(mktemp -d "${TMPDIR:-/tmp}/libnode-exports-test.XXXXXX")"; trap 'rm -rf "$x"' EXIT
exports() { "$NM" -gU "$1" | awk '{print $NF}' | LC_ALL=C sort -u; }

list="$NODE_WORK/libnode.unexported"
[ -s "$list" ] || fail "the build wrote no $list"
LC_ALL=C sort -u "$list" > "$x/hidden"
set -- "$R"/libnode.*.dylib
[ -f "$1" ] || fail "no libnode in $R"
exports "$1" > "$x/lib"
exports "$R/node" > "$x/node"

# (a)
leak="$(LC_ALL=C comm -12 "$x/lib" "$x/hidden" | sed -n 1,10p)"
[ -z "$leak" ] || fail "libnode exports back-fills it must hide: $(echo $leak)"

# (b)
command -v gh > /dev/null 2>&1 || fail "cannot verify against the last release: no gh"
tag="$(gh release list -R Mavergreen/nodejs-24 --exclude-drafts --exclude-pre-releases -L 1 --json tagName -q '.[0].tagName' 2>"$x/gh.err")" \
  || fail "cannot verify against the last release: gh release list failed: $(cat "$x/gh.err")"
[ -n "$tag" ] || fail "cannot verify against the last release: Mavergreen/nodejs-24 has no published release"
sh "$SHIPYARD/fetch_product_pkg.sh" --asset "nodejs-$tag.pkg" node24 "$tag" "$x/base" > /dev/null \
  || fail "cannot verify against the last release: fetching node24 $tag failed"
[ -f "$x/base/bin/node" ] || fail "node24 $tag has no bin/node"
# platform: a release that ships libnode exports Node's surface from it, and its bin/node is thin; one from
#           before libnode exports it all from bin/node. The baseline is what the release exported from both.
set -- "$x/base/bin/node" "$x/base"/lib/libnode.*.dylib
[ -f "$2" ] || set -- "$1"
for b in "$@"; do exports "$b"; done | LC_ALL=C sort -u > "$x/B"
LC_ALL=C sort -u "$x/lib" "$x/node" > "$x/now"
missing="$(LC_ALL=C comm -23 "$x/B" "$x/hidden" | LC_ALL=C comm -23 - "$x/now")"
[ -z "$missing" ] || fail "$(printf '%s\n' "$missing" | wc -l | tr -d ' ') exports of node24 $tag's bin/node and libnode are gone: $(printf '%s\n' "$missing" | sed -n 1,10p | xargs)"

# (c)
LC_ALL=C comm -23 "$x/now" "$x/B" > "$x/new"
"$CL/bin/llvm-cxxfilt" -_ < "$x/new" | sed -e 's/^_//' \
  -e 's/^typeinfo for //' -e 's/^typeinfo name for //' -e 's/^vtable for //' \
  -e 's/^guard variable for //' -e 's/^non-virtual thunk to //' > "$x/new.d"
paste "$x/new" "$x/new.d" | awk -F '\t' '$2 !~ /^(node::|v8::|cppgc::|uv_|napi_|node_api_)/ {print $1}' > "$x/foreign"
[ ! -s "$x/foreign" ] || fail "$(wc -l < "$x/foreign" | tr -d ' ') new exports are not Node's: $(sed -n 1,10p "$x/foreign" | xargs)"
echo "PASS: libnode-exports"
