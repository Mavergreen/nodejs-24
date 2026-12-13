#!/bin/sh
# platform: host-agnostic
#   usage: build/openssl35.sh     makes sure /usr/local/mavergreen/openssl35 holds the pinned openssl35
#          (components/openssl35/version), installing it with shipyard's install-products.sh when it holds
#          another version or nothing, and prints that prefix. Node links its libssl and libcrypto from
#          there, by the path the openssl35 pkg installs them at on 10.9, so the headers, the -L, the
#          rpath and process.config all name the one path users have; on Linux install-products.sh lays
#          the pkg's tree down at that same path.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/msc.sh"
pin="$(tr -d ' \t\r\n' < "$SELF/../components/openssl35/version")"
prefix=/usr/local/mavergreen/openssl35
have=""
[ ! -f "$prefix/mavergreen.plist" ] \
  || have="$(sed -n '/<key>version<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$prefix/mavergreen.plist")"
if [ "$have" != "$pin" ]; then
  echo "openssl35.sh: $prefix holds ${have:-nothing}; installing openssl35 $pin" >&2
  sh "$SHIPYARD/install-products.sh" "openssl35@$pin" >&2
fi
for f in include/openssl/ssl.h lib/libssl.3.dylib lib/libcrypto.3.dylib; do
  [ -e "$prefix/$f" ] || { echo "openssl35.sh: $prefix has no $f" >&2; exit 1; }
done
printf '%s\n' "$prefix"
