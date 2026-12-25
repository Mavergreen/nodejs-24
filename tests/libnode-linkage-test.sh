#!/bin/sh
# platform: host-agnostic
# The built tree is one --shared build: libnode.<M>.dylib (M = NODE_MODULE_VERSION) with upstream's
# @rpath install name, a node, cctest and embedtest that load it, and rpaths that are absolute into the
# prefixes the pkg and its requires install at -- never relative to wherever a binary was copied, so a
# copy of node (an app bundle, a test's temp dir) still loads the installed libnode and nothing beside it.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
fail() { echo "FAIL: $*"; exit 1; }
paths="$(sh "$root/build/paths.sh")"
SRC="$(printf '%s\n' "$paths" | sed -n 's/^SRC=//p')"
PREFIX="$(printf '%s\n' "$paths" | sed -n 's/^PREFIX=//p')"
NODE_VERSION="$(printf '%s\n' "$paths" | sed -n 's/^NODE_VERSION=//p')"
R="$SRC/out/Release"
[ -x "$R/node" ] || { echo "not built ($R/node) -- skipping"; exit 77; }
# platform: the 10.9 guest's test bundle links out/Release/node to the installed node and ships no build tree.
[ ! -L "$R/node" ] || { echo "$R/node is a link to an installed node, not a build -- skipping"; exit 77; }
M="$(sed -n 's/^#define NODE_MODULE_VERSION \([0-9][0-9]*\)$/\1/p' "$SRC/src/node_version.h")"
[ -n "$M" ] || fail "no NODE_MODULE_VERSION in $SRC/src/node_version.h"
CL="$(sh "$root/build/fetch-clang22.sh")"
OTOOL="$CL/bin/llvm-otool"
lib="$R/libnode.$M.dylib"
[ -f "$lib" ] || fail "no $lib -- configure must be --shared"

id="$("$OTOOL" -D "$lib" | sed -n 2p)"
[ "$id" = "@rpath/libnode.$M.dylib" ] || fail "libnode's install name is '$id', not @rpath/libnode.$M.dylib"
vers="$("$OTOOL" -L "$lib" | sed -n 2p)"
case "$vers" in
  *"(compatibility version $M.0.0, current version $NODE_VERSION)"*) ;;
  *) fail "libnode must carry compatibility version $M.0.0 and current version $NODE_VERSION: $vers" ;;
esac

rpaths() { "$OTOOL" -l "$1" | awk '$1 == "cmd" && $2 == "LC_RPATH" {r=1; next} r && $1 == "path" {print $2; r=0}' | LC_ALL=C sort; }
want_exe="$(printf '%s\n' "$PREFIX/lib" /usr/local/mavergreen/libcxx22/lib /usr/local/mavergreen/openssl35/lib | LC_ALL=C sort)"
want_lib="$(printf '%s\n' /usr/local/mavergreen/libcxx22/lib /usr/local/mavergreen/openssl35/lib | LC_ALL=C sort)"
[ "$(rpaths "$lib")" = "$want_lib" ] || fail "libnode's rpaths must be exactly: $(echo $want_lib) -- got: $(echo $(rpaths "$lib"))"
for exe in node cctest embedtest shared_embedtest; do
  [ -f "$R/$exe" ] || { [ "$exe" = shared_embedtest ] && continue; fail "no $R/$exe"; }
  "$OTOOL" -L "$R/$exe" | grep -q "^[[:space:]]*@rpath/libnode\.$M\.dylib " \
    || fail "$exe does not load @rpath/libnode.$M.dylib"
  [ "$(rpaths "$R/$exe")" = "$want_exe" ] \
    || fail "$exe's rpaths must be exactly: $(echo $want_exe) -- got: $(echo $(rpaths "$R/$exe"))"
done
echo "PASS: libnode-linkage"
