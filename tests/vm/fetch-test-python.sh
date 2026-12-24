#!/bin/sh
# platform: host-agnostic -- fetch on the runner, install these verified pkgs in the VM.
#   usage: fetch-test-python.sh DEST
#          Fetches the pinned test Python's pkg, the pinned openssl35 node requires, and every product
#          either requires, transitively, into DEST, each verified against its release's SHA256SUMS, and
#          writes DEST/install-order: one pkg file name per line, requires first, which tests/vm/run.sh
#          installs in that order before node.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/../../build/msc.sh"
. "$SHIPYARD/mavericks_fetch.sh"
dest="${1:?usage: fetch-test-python.sh DEST}"
mkdir -p "$dest"
version="$(cat "$SELF/../../components/test-python/version")"
# spec: INGREDIENTS.md "Acceptance-test Python" -- python315's requires (openssl35, which requires
#       ca-certs) come from install-products.sh's plan against an empty root, at their latest releases,
#       until shipyard QUEUE 271 lets a consumer pin them
empty="$(mktemp -d "${TMPDIR:-/tmp}/fetch-test-python.XXXXXX")"
trap 'rm -rf "$empty"' EXIT
openssl="$(cat "$SELF/../../components/openssl35/version")"
# spec: INGREDIENTS.md "libcxx22" -- node requires the libcxx22 of the clang-22 release the clang22 pin names
libcxx22="$(sh "$SELF/../../build/libcxx22.sh" --version)"
plan="$(sh "$SHIPYARD/install-products.sh" --dry-run --root "$empty" "openssl35@$openssl" "libcxx22@$libcxx22" "python315@$version")"
: > "$dest/install-order"
while read -r verb short ver; do
  [ "$verb" = install ] || { echo "fetch-test-python: unexpected plan line: $verb $short $ver" >&2; exit 1; }
  repo="$(awk -v s="$short" '$1 == s {print $3}' "$SHIPYARD/product-names")"
  [ -n "$repo" ] || { echo "fetch-test-python: $short is not in shipyard's product-names" >&2; exit 1; }
  base="https://github.com/Mavergreen/$repo/releases/download/$ver"
  shipyard_curl "$base/SHA256SUMS" "$dest/SHA256SUMS"
  # platform: one release may ship several products' pkgs (clang-22 ships clang22's and libcxx22's), each
  #           named <short>-<version>.pkg; a release of one product lists a single pkg
  asset="$(awk -v n="$short-$ver.pkg" '$2 == n {print $2}' "$dest/SHA256SUMS")"
  [ -n "$asset" ] || asset="$(awk '$2 ~ /\.pkg$/ {print $2}' "$dest/SHA256SUMS")"
  [ "$(printf '%s\n' "$asset" | grep -c .)" -eq 1 ] || { echo "fetch-test-python: $repo $ver lists no single .pkg" >&2; exit 1; }
  sha="$(awk -v name="$asset" '$2 == name {print $1}' "$dest/SHA256SUMS")"
  shipyard_fetch_verified "$base/$asset" "$sha" "$dest" "$asset"
  printf '%s\n' "$asset" >> "$dest/install-order"
done <<EOF
$plan
EOF
