#!/bin/sh
# platform: host-agnostic
#   usage: build/unexported-symbols.sh INPUT...   prints, sorted, every external symbol the archives and
#          objects INPUT define: Recaulk's librecaulk.a and the compiled 10.9 polyfills, which every target
#          image links. libnode links with this as its -unexported_symbols_list, so an embedder that links its
#          own back-fills never binds one to libnode's copy.
set -eu
[ "$#" -gt 0 ] || { echo "usage: unexported-symbols.sh INPUT..." >&2; exit 2; }
SELF="$(cd "$(dirname "$0")" && pwd)"
CL="${TCP:-$(sh "$SELF/fetch-clang22.sh" 2>/dev/null)}"
for f do
  [ -f "$f" ] || { echo "unexported-symbols.sh: no $f" >&2; exit 1; }
  "$CL/bin/llvm-nm" -g --defined-only "$f"
done | awk 'NF >= 3 {print $3}' | LC_ALL=C sort -u
