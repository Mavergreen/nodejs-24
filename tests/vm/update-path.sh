#!/bin/sh
# platform: macOS-only -- run by tests/vm/run.sh on a fresh 10.9 guest, in place of its install loop.
#   usage: update-path.sh PKG TOOLS REPORT
#          Updates from the last published release (TOOLS/previous/nodejs-*.pkg) to PKG, the way a user
#          would: the previous release over its own requires, then PKG without libcxx22, which PKG's
#          preinstall must refuse, leaving the previous node in place; then libcxx22, then PKG again.
#          Every pkg in TOOLS/install-order is installed by the end. Writes REPORT (markdown).
set -eu
pkg="${1:?usage: update-path.sh PKG TOOLS REPORT}"; tools="${2:?}"; report="${3:?}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
line="$(sed 's/\..*//' "$root/UPSTREAM_VERSION")"
node="/usr/local/mavergreen/node$line/bin/node"
fail() { echo "FAIL: update-path: $*" >&2; exit 1; }
set -- "$tools"/previous/nodejs-*.pkg
[ -f "$1" ] || fail "no previous release's pkg in $tools/previous"
previous="$1"
lib="$(grep '^libcxx22-' "$tools/install-order")" || fail "install-order names no libcxx22 pkg"
inst() { sudo installer -pkg "$1" -target / > "$2" 2>&1; }
# logged FROM LOG: does install.log name libcxx22 after byte FROM? A preinstall's refusal reaches only
# install.log, which syslogd writes after installer exits, so wait up to 10 s for it; the text goes to LOG.
logged() {
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    tail -c +"$(($1 + 1))" /var/log/install.log > "$2.log"
    grep -q libcxx22 "$2.log" && { cat "$2.log" >> "$2"; return 0; }
    sleep 1
  done
  cat "$2.log" >> "$2"; return 1
}
median() {  # $1 = node; prints the median wall-clock milliseconds of 20 runs of node -e 0
  "$1" -e '
    const { execFileSync } = require("child_process"), t = [];
    for (let i = 0; i < 20; i++) { const s = process.hrtime.bigint();
      execFileSync(process.argv[1], ["-e", "0"]); t.push(Number(process.hrtime.bigint() - s) / 1e6); }
    t.sort((a, b) => a - b); console.log(((t[9] + t[10]) / 2).toFixed(1));' "$1"
}
log="$(mktemp -d /tmp/update-path.XXXXXX)"; trap 'rm -rf "$log"' EXIT

while read -r p; do
  [ "$p" = "$lib" ] || inst "$tools/$p" "$log/req" || { cat "$log/req"; fail "installing $p"; }
done < "$tools/install-order"
# platform: once a release requiring libcxx22 is published, the previous release refuses alone too; then the
#           refusal is not this update's to prove, and the report says so.
refusal=yes
mark="$(wc -c < /var/log/install.log)"
if ! inst "$previous" "$log/prev"; then
  logged "$mark" "$log/prev" \
    || { cat "$log/prev"; fail "installing the previous release $(basename "$previous")"; }
  refusal=no
  inst "$tools/$lib" "$log/lib" || { cat "$log/lib"; fail "installing $lib"; }
  inst "$previous" "$log/prev" || { cat "$log/prev"; fail "installing the previous release $(basename "$previous") with libcxx22"; }
fi
was="$("$node" --version)"
before_ms="$(median "$node")"

# spec: Review focus 5 -- the update refuses, naming libcxx22, and leaves the previous node working.
if [ "$refusal" = yes ]; then
  mark="$(wc -c < /var/log/install.log)"
  if inst "$pkg" "$log/refused"; then cat "$log/refused"; fail "$(basename "$pkg") installed without libcxx22"; fi
  logged "$mark" "$log/refused" || { cat "$log/refused"; fail "the refusal does not name libcxx22"; }
  [ "$("$node" --version)" = "$was" ] || fail "the refused update changed node from $was"
  "$node" -e 0 || fail "the refused update left node unable to run"
  inst "$tools/$lib" "$log/lib" || { cat "$log/lib"; fail "installing $lib"; }
fi
inst "$pkg" "$log/update" || { cat "$log/update"; fail "updating to $(basename "$pkg") with libcxx22"; }
after_ms="$(median "$node")"
{
  echo "## Update path"
  echo
  echo "- From $(basename "$previous") ($was) to $(basename "$pkg"), measured in this run on $(sw_vers -productVersion)."
  if [ "$refusal" = yes ]; then
    echo "- Without libcxx22 the installer refused (exit non-zero); its output named libcxx22: \`$(grep -m1 libcxx22 "$log/refused" | sed 's/`//g')\`."
    echo "- After the refusal node still reported $was and ran."
  else
    echo "- Not measured here: the previous release already requires libcxx22, so there is no update without it to refuse."
  fi
  echo "- With $lib installed, the update succeeded."
  echo "- Median of 20 \`node -e 0\` runs: ${before_ms} ms on the previous release, ${after_ms} ms on this pkg. A report, not a gate."
} > "$report"
echo "update path: ok"
