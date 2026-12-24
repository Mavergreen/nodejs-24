#!/bin/sh
# platform: host-agnostic
#   usage: build/libcxx22.sh            makes sure /usr/local/mavergreen/libcxx22 holds the libcxx22 of the
#                                       clang-22 release components/clang22/version names, installing it with
#                                       shipyard's install-products.sh when it holds another version or nothing,
#                                       and prints that prefix
#          build/libcxx22.sh --version  prints that version
#          libnode and every target image link its libc++.1.dylib, by the path its pkg installs it at, so
#          an embedder linking the same file shares one C++ runtime with Node.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
pin="$(tr -d ' \t\r\n' < "$SELF/../components/clang22/version")"
[ -n "$pin" ] || { echo "libcxx22.sh: components/clang22/version is empty" >&2; exit 1; }
case "${1:-}" in
  --version) printf '%s\n' "$pin"; exit 0 ;;
  '') ;;
  *) echo "usage: libcxx22.sh [--version]" >&2; exit 2 ;;
esac
. "$SELF/msc.sh"
prefix=/usr/local/mavergreen/libcxx22
have=""
[ ! -f "$prefix/mavergreen.plist" ] \
  || have="$(sed -n '/<key>version<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$prefix/mavergreen.plist")"
if [ "$have" != "$pin" ]; then
  echo "libcxx22.sh: $prefix holds ${have:-nothing}; installing libcxx22 $pin" >&2
  sh "$SHIPYARD/install-products.sh" "libcxx22@$pin" >&2
fi
for f in lib/libc++.1.dylib lib/libc++abi.1.dylib; do
  [ -e "$prefix/$f" ] || { echo "libcxx22.sh: $prefix has no $f" >&2; exit 1; }
done
printf '%s\n' "$prefix"
