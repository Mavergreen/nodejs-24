#!/bin/sh
# platform: host-agnostic -- the build job (headers to build against) and the runner before the guest (the tree
#           tests/vm/embed-floor.sh compares exports with).
#   usage: fetch-floor.sh DEST
#          Extracts the node24 tree of tests/embed/floor-release, the oldest release whose headers Recaulk's
#          converted apps may have been built against, into DEST (verified against that release's SHA256SUMS by
#          shipyard's fetch_product_pkg.sh), and prints DEST.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/../../build/msc.sh"
dest="${1:?usage: fetch-floor.sh DEST}"
tag="$(tr -d ' \t\r\n' < "$SELF/../embed/floor-release")"
[ -n "$tag" ] || { echo "fetch-floor: tests/embed/floor-release is empty" >&2; exit 1; }
sh "$SHIPYARD/fetch_product_pkg.sh" --asset "nodejs-$tag.pkg" node24 "$tag" "$dest" > /dev/null
set -- "$dest"/lib/libnode.*.dylib
[ -f "$1" ] && [ -f "$dest/include/node/node.h" ] || { echo "fetch-floor: node24 $tag has no libnode and headers" >&2; exit 1; }
printf '%s\n' "$dest"
