#!/bin/sh
# platform: host-agnostic
#   usage: build/build-embed-test.sh STAGED_PREFIX OUTDIR   builds tests/embed's host-loop embedder against the node
#          tree staged at STAGED_PREFIX (its include/node and lib/libnode.M.dylib), as an embedder would: clang22,
#          exactly build/embedder-flags, libcxx22's libc++.1.dylib through ld64.lld itself (no hidden libc++).
#          OUTDIR gets three files:
#            host-loop                 links @rpath/libnode.M.dylib, with rpaths into $PREFIX/lib and libcxx22's lib
#            host-loop-dlopen          no rpath and no libnode load command; dlopens $PREFIX/lib/libnode.M.dylib
#            libhost-loop-core.dylib   host-loop as a dylib with a C-linkage host_loop_main, naming libnode and
#                                      libc++ by absolute path, for host-loop-dlopen to load after libnode
set -eu
[ "$#" -eq 2 ] || { echo "usage: build-embed-test.sh STAGED_PREFIX OUTDIR" >&2; exit 2; }
t="$1"; out="$2"
SELF="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
. "$SELF/paths.sh"
TCP="${TCP:-$(sh "$SELF/fetch-clang22.sh")}"
h="$t/include/node/node_version.h"
[ -f "$h" ] || { echo "build-embed-test.sh: no $h" >&2; exit 1; }
m="$(sed -n 's/^#define NODE_MODULE_VERSION \([0-9][0-9]*\)$/\1/p' "$h")"
libnode="libnode.$m.dylib"
[ -f "$t/lib/$libnode" ] || { echo "build-embed-test.sh: no $t/lib/$libnode" >&2; exit 1; }
lx=/usr/local/mavergreen/libcxx22/lib
[ -f "$lx/libc++.1.dylib" ] || { echo "build-embed-test.sh: no $lx/libc++.1.dylib (build/libcxx22.sh installs it)" >&2; exit 1; }
flags="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d' -e '/^#/d' "$SELF/embedder-flags")"
src="$MAVERICKS_ROOT/tests/embed"
mkdir -p "$out"
# spec: INGREDIENTS.md "libcxx22" -- an embedder shares libnode's C++ runtime: ld64.lld itself, never portable-ld
link="--ld-path=$TCP/bin/ld64.lld"
defs="-DHOST_LOOP_PREFIX=\"$PREFIX\" -DHOST_LOOP_LIBNODE=\"$libnode\""
# shellcheck disable=SC2086 # $flags and $defs are one argument per word by construction
"$TCP/bin/clang++" $flags $defs -I"$t/include/node" "$src/host-loop.cc" "$src/host-loop-nsapp.mm" -o "$out/host-loop" \
  $link "$lx/libc++.1.dylib" "$t/lib/$libnode" -framework CoreFoundation -framework AppKit -framework ApplicationServices \
  -Wl,-rpath,"$PREFIX/lib" -Wl,-rpath,"$lx"
# shellcheck disable=SC2086
"$TCP/bin/clang++" $flags $defs -DHOST_LOOP_CORE -dynamiclib -I"$t/include/node" "$src/host-loop.cc" "$src/host-loop-nsapp.mm" \
  -o "$out/libhost-loop-core.dylib" -install_name @loader_path/libhost-loop-core.dylib \
  $link "$lx/libc++.1.dylib" "$t/lib/$libnode" -framework CoreFoundation -framework AppKit -framework ApplicationServices
"$TCP/bin/llvm-install-name-tool" -change "@rpath/$libnode" "$PREFIX/lib/$libnode" \
  -change @rpath/libc++.1.dylib "$lx/libc++.1.dylib" "$out/libhost-loop-core.dylib"
# shellcheck disable=SC2086
"$TCP/bin/clang" $defs "$src/host-loop-dlopen.c" -o "$out/host-loop-dlopen" $link
echo "$out"
