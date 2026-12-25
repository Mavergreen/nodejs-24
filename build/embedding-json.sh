#!/bin/sh
# platform: host-agnostic
#   usage: build/embedding-json.sh STAGED_PREFIX RELEASE   prints share/node/embedding.json (schema 1) for the
#          node tree at STAGED_PREFIX, released as RELEASE: the versions from include/node/node_version.h,
#          libnode's path and install name, the startup snapshot and headers, the C++ runtime an embedder must
#          share (libcxx22 at components/libcxx22/floor or newer) and build/embedder-flags split into defines
#          and cxxflags. Exits 1, naming the file, when the tree lacks what it describes. No python: it runs
#          wherever package.sh does.
set -eu
[ "$#" -eq 2 ] || { echo "usage: embedding-json.sh STAGED_PREFIX RELEASE" >&2; exit 2; }
t="$1"; release="$2"
SELF="$(cd "$(dirname "$0")" && pwd)"
h="$t/include/node/node_version.h"
[ -f "$h" ] || { echo "embedding-json.sh: no $h" >&2; exit 1; }
def() {
  _v="$(sed -n "s/^#define $1 \([0-9][0-9]*\)\$/\1/p" "$h")"
  [ -n "$_v" ] || { echo "embedding-json.sh: $h defines no $1" >&2; exit 1; }
  printf '%s\n' "$_v"
}
major="$(def NODE_MAJOR_VERSION)"; minor="$(def NODE_MINOR_VERSION)"; patch="$(def NODE_PATCH_VERSION)"
modules="$(def NODE_MODULE_VERSION)"; napi="$(def NODE_API_SUPPORTED_VERSION_MAX)"
dylib="lib/libnode.$modules.dylib"
[ -f "$t/$dylib" ] || { echo "embedding-json.sh: no $t/$dylib" >&2; exit 1; }
CL="${TCP:-$(sh "$SELF/fetch-clang22.sh" 2>/dev/null)}"
id="$("$CL/bin/llvm-otool" -D "$t/$dylib" | sed -n 2p)"
[ -n "$id" ] || { echo "embedding-json.sh: $t/$dylib has no install name" >&2; exit 1; }
floor="$(tr -d ' \t\r\n' < "$SELF/../components/libcxx22/floor")"
[ -n "$floor" ] || { echo "embedding-json.sh: components/libcxx22/floor is empty" >&2; exit 1; }
# list PATTERN STRIP: build/embedder-flags' lines that match (or, with !, do not), JSON-quoted, comma-joined.
list() {
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' -e '/^#/d' "$SELF/embedder-flags" \
    | if [ "$1" = defines ]; then sed -n 's/^-D//p'; else sed '/^-D/d'; fi \
    | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/.*/"&"/' | paste -sd, -
}
cat <<JSON
{
  "schema": 1,
  "release": "$release",
  "node_version": "$major.$minor.$patch",
  "module_version": $modules,
  "napi_version": $napi,
  "arch": "x86_64",
  "min_macos": "10.9",
  "dylib": "$dylib",
  "install_name": "$id",
  "startup_snapshot": "lib/node/startup.blob",
  "headers": "include/node",
  "cxx_runtime": { "product": "libcxx22", "min_version": "$floor" },
  "defines": [ $(list defines) ],
  "cxxflags": [ $(list cxxflags) ]
}
JSON
