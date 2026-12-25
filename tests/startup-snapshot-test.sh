#!/bin/sh
# platform: macOS-only -- runs the installed x86_64 node and libnode; the 10.9 guest runs it on the run's pkg.
# The default startup snapshot is <prefix>/lib/node/startup.blob, found beside the libnode that is loaded, never
# beside the executable: bin/node and its link-farm names load the installed blob, an executable anywhere else
# (an .app with a blob planted beside it) loads the installed one too, and any problem with the blob means
# "start without a snapshot", never a failed start.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
. "$here/lib/x86_64.sh"
PREFIX="$(sh "$root/build/paths.sh" | sed -n 's/^PREFIX=//p')"
NODE="$PREFIX/bin/node"
set -- "$PREFIX"/lib/libnode.*.dylib
[ -x "$NODE" ] && [ -f "$1" ] || { echo "no installed node with libnode in $PREFIX -- skipping"; exit 77; }
lib="$1"
x86_64_or_skip
fail() { echo "FAIL: $*"; exit 1; }
blob="$PREFIX/lib/node/startup.blob"
[ -s "$blob" ] || fail "no installed $blob"

# platform: /tmp and /var are symlinks into /private on macOS; libnode logs realpath()s, so x is canonical.
x="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/startup-snapshot-test.XXXXXX")" && pwd -P)"; trap 'rm -rf "$x"' EXIT
# run LABEL ARGS...: runs ARGS -e 'console.log("ran")' with the snapshot log on; fails unless it ran.
run() {
  _label="$1"; shift
  _out="$(NODE_DEBUG_NATIVE=SNAPSHOT_SERDES "$@" -e 'console.log("ran")' 2>"$x/err")" \
    || fail "$_label: node failed to start -- a default snapshot must never stop node: $(cat "$x/err")"
  [ "$_out" = ran ] || fail "$_label: node did not run the script (got '$_out')"
}
looked() { grep -qxF "Mavergreen default startup snapshot: $1" "$x/err"; }
loaded() { grep -q 'SnapshotData::FromBlob() read [0-9]* bytes' "$x/err"; }

# Review focus 1: bin/node and its link-farm names.
for n in "$NODE" /usr/local/mavergreen/bin/node-24 /usr/local/mavergreen/bin/node; do
  run "$n" "$n"
  looked "$blob" || fail "$n did not look for $blob: $(cat "$x/err")"
  loaded || fail "$n did not load $blob"
done

# Review focus 3: an executable in an .app, with a non-blob planted where the old lookup would read it.
app="$x/Some App.app/Contents"
mkdir -p "$app/MacOS" "$app/lib/node"
cp "$NODE" "$app/MacOS/node"
echo "not a snapshot" > "$app/lib/node/startup.blob"
run "an .app's node" "$app/MacOS/node"
looked "$blob" || fail "an .app's node did not look for the installed $blob: $(cat "$x/err")"
grep -qF "$app/lib/node/startup.blob" "$x/err" && fail "an .app's node looked at the planted blob"
loaded || fail "an .app's node did not load the installed $blob"

run "--no-node-snapshot" "$NODE" --no-node-snapshot
loaded && fail "--no-node-snapshot still loaded the default blob"
cp "$blob" "$x/good.blob"
run "--snapshot-blob" "$NODE" --snapshot-blob "$x/good.blob"
loaded || fail "an explicit --snapshot-blob was not loaded"

# The rest runs a copy of libnode (DYLD_LIBRARY_PATH), so blobs are planted beside it, never in the install.
mkdir -p "$x/lib/node"
cp "$lib" "$x/lib/"
under() { _l="$1"; shift; run "$_l" env DYLD_LIBRARY_PATH="$x/lib" "$@"; }
# Review focus 2: no blob at all.
under "no blob" "$NODE"
looked "$x/lib/node/startup.blob" || fail "a copied libnode did not look beside itself: $(cat "$x/err")"
loaded && fail "a blob was loaded with none beside libnode"
cp "$x/good.blob" "$x/lib/node/startup.blob"
under "a good blob beside the copy" "$NODE"
loaded || fail "the blob beside a copied libnode was not loaded"
perl -0777 -pi -e 's/\Q24.\E(\d+)\.(\d+)/"24.$1." . ($2 == 9 ? 8 : 9)/e' "$x/lib/node/startup.blob"
cmp -s "$x/lib/node/startup.blob" "$x/good.blob" && fail "could not forge a stale blob for the test"
under "stale blob" "$NODE"
loaded && fail "a blob from another Node version was loaded"
head -c 100000 /dev/urandom > "$x/lib/node/startup.blob"
under "garbage blob" "$NODE"
loaded && fail "a garbage blob was loaded"
echo "PASS: startup-snapshot"
