#!/bin/sh
# platform: host-agnostic -- fetch on the runner, install in the VM.
#   usage: fetch-previous.sh DEST
#          Fetches the last published node24 release's pkg into DEST/previous/, verified against that
#          release's SHA256SUMS, for tests/vm/update-path.sh. Needs gh and a token that can list releases.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/../../build/msc.sh"
. "$SHIPYARD/mavericks_fetch.sh"
dest="${1:?usage: fetch-previous.sh DEST}/previous"
tag="$(gh release list -R Mavergreen/nodejs-24 --exclude-drafts --exclude-pre-releases -L 1 --json tagName -q '.[0].tagName')"
[ -n "$tag" ] || { echo "fetch-previous: Mavergreen/nodejs-24 has no published release" >&2; exit 1; }
rm -rf "$dest"; mkdir -p "$dest"
base="https://github.com/Mavergreen/nodejs-24/releases/download/$tag"
shipyard_curl "$base/SHA256SUMS" "$dest/SHA256SUMS"
asset="nodejs-$tag.pkg"
sha="$(awk -v name="$asset" '$2 == name {print $1}' "$dest/SHA256SUMS")"
[ -n "$sha" ] || { echo "fetch-previous: $tag's SHA256SUMS lists no $asset" >&2; exit 1; }
shipyard_fetch_verified "$base/$asset" "$sha" "$dest" "$asset"
rm "$dest/SHA256SUMS"
