#!/bin/sh
# platform: host-agnostic
# build/embedding-json.sh describes libnode for an embedder, in the one file Recaulk reads (schema 1): what to
# link, by what install name, against which headers, startup snapshot and C++ runtime, with which defines and
# flags, all read from the staged tree, never assumed; it refuses a tree whose dylib is missing.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
fail() { echo "FAIL: $*"; exit 1; }
CL="$(sh "$root/build/fetch-clang22.sh")"
x="$(mktemp -d "${TMPDIR:-/tmp}/embedding-json-test.XXXXXX")"; trap 'rm -rf "$x"' EXIT
t="$x/stage"
# fixture: a made-up Node (91.92.93, modules 900, N-API 77), so no real or upstream version appears here.
mkdir -p "$t/include/node" "$t/lib/node"
cat > "$t/include/node/node_version.h" <<'EOF'
#define NODE_MAJOR_VERSION 91
#define NODE_MINOR_VERSION 92
#define NODE_PATCH_VERSION 93
#define NODE_MODULE_VERSION 900
#define NODE_API_SUPPORTED_VERSION_MAX 77
EOF
: > "$x/empty.c"
"$CL/bin/clang" -dynamiclib "$x/empty.c" -o "$t/lib/libnode.900.dylib"
"$CL/bin/llvm-install-name-tool" -id @rpath/libnode.900.dylib "$t/lib/libnode.900.dylib"
sh "$root/build/embedding-json.sh" "$t" 91.92.93-mavericks.99 > "$x/out.json" || fail "the writer failed on a complete tree"
floor="$(tr -d ' \t\r\n' < "$root/components/libcxx22/floor")"
python3 -I - "$x/out.json" "$root/build/embedder-flags" "$floor" <<'EOF' || exit 1
import json, sys
j = json.load(open(sys.argv[1]))
lines = [l.strip() for l in open(sys.argv[2]) if l.strip() and not l.lstrip().startswith("#")]
want = {
    "schema": 1, "release": "91.92.93-mavericks.99", "node_version": "91.92.93",
    "module_version": 900, "napi_version": 77, "arch": "x86_64", "min_macos": "10.9",
    "dylib": "lib/libnode.900.dylib", "install_name": "@rpath/libnode.900.dylib",
    "startup_snapshot": "lib/node/startup.blob", "headers": "include/node",
    "cxx_runtime": {"product": "libcxx22", "min_version": sys.argv[3]},
    "defines": [l[2:] for l in lines if l.startswith("-D")],
    "cxxflags": [l for l in lines if not l.startswith("-D")],
}
if set(j) != set(want):
    print("FAIL: keys %s, want %s" % (sorted(j), sorted(want))); sys.exit(1)
bad = ["%s is %r, want %r" % (k, j[k], w) for k, w in want.items() if j[k] != w or type(j[k]) is not type(w)]
if bad:
    print("FAIL: " + "; ".join(bad)); sys.exit(1)
if not want["defines"] or not want["cxxflags"]:
    print("FAIL: build/embedder-flags gives no defines or no cxxflags"); sys.exit(1)
EOF
rm "$t/lib/libnode.900.dylib"
if sh "$root/build/embedding-json.sh" "$t" 91.92.93-mavericks.99 > /dev/null 2> "$x/err"; then
  fail "the writer succeeded with no libnode in the tree"
fi
grep -q 'libnode.900.dylib' "$x/err" || fail "the writer's refusal does not name the missing dylib: $(cat "$x/err")"
echo "PASS: embedding-json"
