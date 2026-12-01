#!/bin/sh
# platform: host-agnostic
#   usage: sh build/full-version.sh [auto|local]
#          Prints this build's full version, <UPSTREAM_VERSION>-mavericks.N: the gitignored VERSION, else
#          what shipyard's release-version.sh derives, written to VERSION. Refuses a VERSION left over from
#          another upstream: the pkg, the updater and the manifest all carry this one string.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
. "$SELF/msc.sh"
upstream="$(tr -d '[:space:]' < "$MAVERICKS_ROOT/UPSTREAM_VERSION")"
if [ -f "$MAVERICKS_ROOT/VERSION" ]; then
  full="$(tr -d '[:space:]' < "$MAVERICKS_ROOT/VERSION")"
else
  full="$(sh "$SHIPYARD/release-version.sh" --product node24 --root "$MAVERICKS_ROOT" --mode "${1:-auto}")"
  printf '%s\n' "$full" > "$MAVERICKS_ROOT/VERSION"
fi
[ -n "$full" ] || { echo "full-version.sh: $MAVERICKS_ROOT/VERSION is empty -- delete it to re-derive" >&2; exit 1; }
[ "${full%-mavericks.*}" = "$upstream" ] \
  || { echo "full-version.sh: VERSION ($full) is stale for upstream $upstream -- delete $MAVERICKS_ROOT/VERSION" >&2; exit 1; }
printf '%s\n' "$full"
