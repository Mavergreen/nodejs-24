#!/bin/sh
# platform: macOS-only -- run by tests/vm/run.sh on the 10.9 guest, after the run's pkg is installed.
#   usage: embed-floor.sh FLOOR_TREE HOST_LOOP_DIR REPORT [INSTALLED_LIBNODE]
#          Does a C++ embedder built against the floor release (tests/embed/floor-release, the oldest node24 whose
#          headers Recaulk's converted apps may carry) still work with this run's libnode?
#            1. every node:: and v8:: name the floor's libnode exports, the installed libnode still exports;
#            2. tests/embed-host-loop-test.sh passes with HOST_LOOP_DIR's host-loop, built against the floor's
#               headers and loading the installed libnode.
#          Writes REPORT (markdown). Exits 1 if either fails, unless tests/embed/floor-break-accepted names $FULL:
#          then the break is reported and the run goes on. Failing holds the release: publish needs this job.
# spec: Recaulk 2026-12-26 -- a break doesn't make a release wrong, but Recaulk must hear before it publishes.
set -eu
floor="${1:?usage: embed-floor.sh FLOOR_TREE HOST_LOOP_DIR REPORT [INSTALLED_LIBNODE]}"; dir="${2:?}"; report="${3:?}"; installed="${4:-}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
: "${FULL:?embed-floor: FULL must name the release under test}"
tag="$(tr -d ' \t\r\n' < "$root/tests/embed/floor-release")"
set -- "$floor"/lib/libnode.*.dylib
[ -f "$1" ] || { echo "FAIL: embed-floor: no libnode in the floor tree $floor"; exit 1; }
old="$1"
if [ -n "$installed" ]; then new="$installed"; else
  line="$(sed 's/\..*//' "$root/UPSTREAM_VERSION")"
  set -- "/usr/local/mavergreen/node$line/lib/$(basename "$old")"
  new="$1"
fi
[ -f "$new" ] || { echo "FAIL: embed-floor: no $new for the floor's $(basename "$old")"; exit 1; }
CL="$(sh "$root/build/fetch-clang22.sh")"
x="$(mktemp -d "${TMPDIR:-/tmp}/embed-floor.XXXXXX")"; trap 'rm -rf "$x"' EXIT
names() { "$CL/bin/llvm-nm" -gU "$1" | awk '{print $NF}' | LC_ALL=C sort -u; }
names "$old" > "$x/old"; names "$new" > "$x/new"
LC_ALL=C comm -23 "$x/old" "$x/new" > "$x/gone.all"
"$CL/bin/llvm-cxxfilt" -_ < "$x/gone.all" > "$x/gone.d"
paste "$x/gone.all" "$x/gone.d" | awk -F '\t' '$2 ~ /^(node|v8)::/ || $2 ~ /^(typeinfo|typeinfo name|vtable|non-virtual thunk to) (for )?(node|v8)::/ {print $2}' > "$x/gone"
exports=ok; [ ! -s "$x/gone" ] || exports=broken
run=ok
HOST_LOOP_DIR="$dir" HOST_LOOP_FINDINGS="" sh "$root/tests/embed-host-loop-test.sh" > "$x/run.log" 2>&1 || run=broken
ngone="$(wc -l < "$x/gone" | tr -d ' ')"
accepted=no
if [ -f "$root/tests/embed/floor-break-accepted" ] && grep -qxF "$FULL" "$root/tests/embed/floor-break-accepted"; then accepted=yes; fi
{
  echo "## Embedder floor ($tag)"
  echo
  echo "- Floor: $tag. This release: $FULL."
  if [ "$(sed 's/-mavericks.*//' "$root/UPSTREAM_VERSION")" = "${tag%%-mavericks*}" ]; then
    echo "- The floor and this release are the same upstream Node, so this proves nothing yet about compatibility across upstream releases. The first upstream bump makes it real."
  fi
  echo "- An embedder built against $tag's headers, run on this release's libnode ($FULL): $run."
  echo "- node:: and v8:: names $tag's libnode exports that this one no longer does: $ngone."
  sed -n '1,50s/^/  - /p' "$x/gone"
  if [ "$run" = broken ]; then echo "- The embed test's last lines:"; tail -n 15 "$x/run.log" | sed 's/^/      /'; fi
  [ "$accepted" = no ] || echo "- Accepted: tests/embed/floor-break-accepted names $FULL, so this break does not hold the release."
} > "$report"
cat "$report"
[ "$exports$run" = okok ] && exit 0
[ "$accepted" = yes ] && exit 0
echo "FAIL: embed-floor: $FULL breaks embedders built against $tag; tell Recaulk, then raise tests/embed/floor-release or add $FULL to tests/embed/floor-break-accepted"
exit 1
