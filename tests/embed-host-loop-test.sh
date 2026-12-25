#!/bin/sh
# platform: macOS-only -- runs the host-loop embedder against the installed libnode on 10.9 x86_64.
# spec: INGREDIENTS.md "libnode" -- a host that owns its main thread's CFRunLoop drives libnode's event loop: timers,
#       microtasks, nextTick, immediates, async fs, workers, child processes beside the host's own child,
#       beforeExit/exit, process.exit and an uncaught error, with and without the installed startup snapshot, and
#       through a dlopen of libnode from a host with no rpath. Run from an .app path with a space and no tty.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
. "$here/lib/x86_64.sh"
paths="$(sh "$root/build/paths.sh")"
SRC="$(printf '%s\n' "$paths" | sed -n 's/^SRC=//p')"
PREFIX="$(printf '%s\n' "$paths" | sed -n 's/^PREFIX=//p')"
R="$SRC/out/Release"
[ -x "$R/host-loop" ] || { echo "no host-loop in $R -- skipping"; exit 77; }
x86_64_or_skip
set -- "$PREFIX"/lib/libnode.*.dylib
[ -f "$1" ] || { echo "FAIL: no installed libnode in $PREFIX/lib"; exit 1; }
fail() { echo "FAIL: $*"; exit 1; }
x="$(mktemp -d "${TMPDIR:-/tmp}/embed-host-loop-test.XXXXXX")"; trap 'rm -rf "$x"' EXIT
app="$x/Host App.app/Contents/MacOS"
mkdir -p "$app"
cp "$R/host-loop" "$R/host-loop-dlopen" "$R/libhost-loop-core.dylib" "$app/"
cases="$root/tests/embed/cases"

# run NAME [HOST-ARGS...] CASE: runs with no tty; sets $status, $x/NAME.out (stdout) and $x/NAME.err.
run() {
  _n="$1"; shift
  _host="$app/host-loop"
  if [ "$1" = --dlopen ]; then _host="$app/host-loop-dlopen"; shift; fi
  status=0
  "$_host" "$@" < /dev/null > "$x/$_n.out" 2> "$x/$_n.err" || status=$?
  tail -1 "$x/$_n.err" | grep -q '^TIMING init=[0-9]* run=[0-9]*$' \
    || fail "$_n: stderr's last line is no TIMING line: $(tail -3 "$x/$_n.err")"
}
ok() { [ "$status" -eq 0 ] || fail "$1: exit status $status: $(tail -5 "$x/$1.err")"; }
has() { grep -qxF "EVENT $2" "$x/$1.out" || fail "$1: no 'EVENT $2' in: $(tr '\n' '|' < "$x/$1.out")"; }
line() { grep -nxF "EVENT $2" "$x/$1.out" | sed -n '1s/:.*//p'; }
timers() {
  ok "$1"
  for e in timeout immediate microtask nextTick; do has "$1" "$e"; done
  [ "$(line "$1" nextTick)" -lt "$(line "$1" microtask)" ] && [ "$(line "$1" microtask)" -lt "$(line "$1" immediate)" ] \
    || fail "$1: want nextTick, microtask, immediate in that order: $(tr '\n' '|' < "$x/$1.out")"
}

run timers "$cases/timers.js"; timers timers
run fs "$cases/fs.js"; ok fs; has fs fs-read
run worker "$cases/worker.js"; ok worker; has worker worker-message
run child --host-child "$cases/child.js"; ok child; has child "child-exit 0"; has child host-child-reaped
run beforeexit "$cases/beforeexit.js"; ok beforeexit
want="$(printf 'EVENT beforeExit\nEVENT late-timer\nEVENT beforeExit\nEVENT exit\n')"
[ "$(grep -E '^EVENT (beforeExit|late-timer|exit)$' "$x/beforeexit.out")" = "$want" ] \
  || fail "beforeexit: want beforeExit, late-timer, beforeExit, exit exactly: $(tr '\n' '|' < "$x/beforeexit.out")"
run exit-code "$cases/exit-code.js"
[ "$status" -eq 7 ] || fail "exit-code: exit status $status, want 7"
has exit-code host-after-exit
grep -q 'EVENT unreachable' "$x/exit-code.out" && fail "exit-code: a timer ran after process.exit"
run throw "$cases/throw.js"
[ "$status" -eq 1 ] || fail "throw: exit status $status, want 1"
grep -q 'Error: host-loop uncaught' "$x/throw.err" && grep -q '^    at ' "$x/throw.err" \
  || fail "throw: stderr has no stack: $(cat "$x/throw.err")"

run snapshot-yes --snapshot=yes "$cases/timers.js"; timers snapshot-yes
run snapshot-no --snapshot=no "$cases/timers.js"; timers snapshot-no
# Review focus 2: no blob where the host looks.
run snapshot-missing --snapshot="$x/no-such.blob" "$cases/timers.js"; timers snapshot-missing
has snapshot-missing snapshot-fallback
head -c 100000 /dev/urandom > "$x/garbage.blob"
run snapshot-garbage --snapshot="$x/garbage.blob" "$cases/timers.js"; timers snapshot-garbage
has snapshot-garbage snapshot-fallback
# Review focus 4: dlopen of the absolute libnode path, RTLD_NOW|RTLD_LOCAL, from a host with no rpath.
run dlopen --dlopen "$cases/timers.js"; timers dlopen; has dlopen dlopen-libnode

for n in snapshot-yes snapshot-no; do
  echo "$n: $(grep -E '^EVENT snapshot-' "$x/$n.out" || echo 'EVENT (none)') $(tail -1 "$x/$n.err")"
done
echo "PASS: embed-host-loop"
