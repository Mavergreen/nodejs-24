#!/bin/sh
# platform: host-agnostic
# build.sh must assemble the ./configure invocation: a --shared build (libnode and a bin/node that links it), with the per-line prefix --
# plus, in modern MODE, the flags that tell Node it is not building for the host it runs on.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
L="$(tr -d '[:space:]' < "$root/UPSTREAM_VERSION" | sed 's/\..*//')"
o=/usr/local/mavergreen/openssl35
base="--prefix=/usr/local/mavergreen/node$L --with-intl=full-icu --download=all --shared --without-node-snapshot"
base="$base --shared-openssl --shared-openssl-includes=$o/include --shared-openssl-libpath=$o/lib --openssl-use-def-ca-store"
fail=0

check() { # name expected actual
  if [ "$2" != "$3" ]; then echo "FAIL $1:"; echo "  expected: $2"; echo "  actual:   $3"; fail=1; fi
}

out_native="$(MODE=mavericks sh "$root/build/build.sh" configure-args)"
check native "$base" "$out_native"

out_cross="$(MODE=modern sh "$root/build/build.sh" configure-args)"
check cross "$base --dest-cpu=x64 --dest-os=mac --cross-compiling" "$out_cross"

[ "$fail" -eq 0 ] && echo "PASS: configure-args"
exit "$fail"
