#!/bin/sh
# platform: macOS-only -- required acceptance of the run's installed pkg on Mac OS X 10.9.
set -eu
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
: "${FULL:?workflow must supply its resolved release version}"
[ "$(sw_vers -productVersion)" = 10.9.5 ]
upstream="$(cat UPSTREAM_VERSION)"
line="${upstream%%.*}"
prefix="/usr/local/mavergreen/node$line"
pkg="$root/dist/nodejs-$FULL.pkg"
[ -f "$pkg" ]
# spec: tests/vm/fetch-test-python.sh -- install-order lists node's requires and the test Python, each
#       after its own; tests/vm/update-path.sh installs them all, updating from the last release to this pkg
mkdir -p "$root/vm-results"
sh tests/vm/update-path.sh "$pkg" "$root/test-tools" "$root/vm-results/update-path.md"
manifest="$prefix/mavergreen.plist"
[ "$(/usr/libexec/PlistBuddy -c 'Print :version' "$manifest")" = "$FULL" ]
[ "$("$prefix/bin/node" --version)" = "v$upstream" ]
# spec: INGREDIENTS.md "libnode" -- the installed share/node/embedding.json agrees with the node it describes
"$prefix/bin/node" -e '
  const fs = require("fs"), path = require("path"), prefix = process.argv[1];
  const j = JSON.parse(fs.readFileSync(path.join(prefix, "share/node/embedding.json"), "utf8"));
  const want = { schema: 1, node_version: process.versions.node,
    module_version: Number(process.versions.modules), napi_version: Number(process.versions.napi) };
  for (const k in want) if (j[k] !== want[k]) throw new Error(`embedding.json ${k} is ${j[k]}, want ${want[k]}`);
  if (j.release !== process.env.FULL) throw new Error(`embedding.json release is ${j.release}, want ${process.env.FULL}`);
  for (const k of ["dylib", "headers", "startup_snapshot"])
    if (!fs.existsSync(path.join(prefix, j[k]))) throw new Error(`embedding.json ${k} names ${j[k]}, absent in ${prefix}`);
  console.log("embedding.json agrees with the installed node");
' "$prefix"
PATH="$prefix/bin:/usr/local/mavergreen/bin:$PATH"; export PATH
for command in npm npx corepack; do "$prefix/bin/$command" --version; done
# spec: build/hooks.sh -- postinstall generates the startup snapshot on the actual target.
[ -s "$prefix/lib/node/startup.blob" ]
app="/Library/Application Support/Mavergreen/node$line-updater.app"
[ -x "$app/Contents/MacOS/node$line-updater" ]
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$FULL" ]
[ -f "/Library/LaunchAgents/dev.mavergreen.nodejs.node$line-updatecheck.plist" ]
NODE_DEBUG_NATIVE=SNAPSHOT_SERDES "$prefix/bin/node" -e 'console.log("installed node runs")' 2>snapshot.log
grep 'SnapshotData::FromBlob() read [0-9]* bytes' snapshot.log
PYTHON=/usr/local/mavergreen/python315/bin/python3.15
"$PYTHON" --version
PATH="$(dirname "$PYTHON"):$PATH"; export PATH
SHIPYARD_SCRIPTS="$root/.shipyard-scripts"; export SHIPYARD_SCRIPTS
work="$(mktemp -d /tmp/node-vm-tests.XXXXXX)"
fixture_binary=""
trap '[ -z "$fixture_binary" ] || sudo rm -f "$fixture_binary"; rm -rf "$work"' EXIT HUP INT TERM
mkdir -p "$work/node-v$upstream"
# platform: keep non-ASCII fixture paths intact with Mavericks tar, even in a C-locale shell.
LC_ALL=en_US.UTF-8 tar -xzf dist/node-vm-tests.tar.gz -C "$work/node-v$upstream"
[ "$(cat "$work/node-v$upstream/MAVERGREEN_UPSTREAM_VERSION")" = "$upstream" ]
# platform: upstream resolves companions beside process.execPath and compares their argv paths;
# a symlink resolves elsewhere on Darwin, so the temporary fixture must be a real file.
[ ! -e "$prefix/bin/embedtest" ] && [ ! -L "$prefix/bin/embedtest" ]
sudo cp "$work/node-v$upstream/out/Release/embedtest" "$prefix/bin/embedtest"
fixture_binary="$prefix/bin/embedtest"
NODE_WORK="$work"; export NODE_WORK
# spec: acceptance on real 10.9 -- mandatory guest checks must not turn exit 77 into green.
sh tests/smoke-test.sh
sh tests/startup-snapshot-test.sh
sh tests/embed-host-loop-test.sh
{ echo; cat "$root/vm-results/update-path.md"; } >> "$root/vm-results/embedding-findings.md"
# spec: INGREDIENTS.md "Trust" -- node gives every row of ca-certs' consumer table its verdict.
sh tests/vm/trust-table.sh "$prefix/bin/node"
# spec: Task 10 -- the upstream suites prove the installed libnode: no libnode rides in the test bundle, and
#       the test binaries bind the installed one, through their absolute rpath, and no other.
found="$(find "$work" -name 'libnode*')"
[ -z "$found" ] || { echo "FAIL: the test bundle carries a libnode: $found"; exit 1; }
want="$(cd "$prefix/lib" && echo "$prefix/lib/"libnode.*.dylib)"
[ -f "$want" ] || { echo "FAIL: $prefix/lib has no single libnode.<M>.dylib"; exit 1; }
for t in "$work/node-v$upstream/out/Release/cctest" "$prefix/bin/embedtest"; do
  bound="$(DYLD_PRINT_LIBRARIES=1 "$t" --gtest_list_tests </dev/null 2>&1 >/dev/null | sed -n 's/^dyld: loaded: //p' | grep libnode || true)"
  [ "$bound" = "$want" ] || { echo "FAIL: $t loads libnode from '${bound:-nowhere}', want $want"; exit 1; }
done
echo "test binaries bind $want"
cd "$work/node-v$upstream"
out/Release/cctest --gtest_output="xml:$root/vm-results/cctest.xml"
"$PYTHON" tools/test.py --mode=release --shell="$prefix/bin/node" \
  -j 2 -p tap --logfile "$root/vm-results/upstream.tap" \
  default pummel addons js-native-api node-api sqlite embedding benchmark
cd "$root"
MAVERICKS_TAGS="" MAVERICKS_TEST_JOBS=1 SHIPYARD_SCRIPTS="$root/.shipyard-scripts" \
  sh .shipyard-scripts/run-repo-tests.sh
