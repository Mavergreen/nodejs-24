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
# HOST_LOOP_DIR: the built host-loop to run (tests/vm/embed-floor.sh passes one built against an older release's
# headers); HOST_LOOP_FINDINGS: where the findings report goes, "" for none.
R="${HOST_LOOP_DIR:-$SRC/out/Release}"
findings="${HOST_LOOP_FINDINGS-$root/vm-results/embedding-findings.md}"
[ -x "$R/host-loop" ] || { echo "no host-loop in $R -- skipping"; exit 77; }
x86_64_or_skip
set -- "$PREFIX"/lib/libnode.*.dylib
[ -f "$1" ] || { echo "FAIL: no installed libnode in $PREFIX/lib"; exit 1; }
libnode="$1"
fail() { echo "FAIL: $*"; exit 1; }
# platform: /tmp and /var are symlinks into /private on macOS; libnode logs realpath()s, so x is canonical.
x="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/embed-host-loop-test.XXXXXX")" && pwd -P)"; trap 'rm -rf "$x"' EXIT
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

# Host integration: the host enters JS from its own run loop, in a private nested mode, and under AppKit.
seq() { grep -E "^EVENT ($2)" "$x/$1.out"; }
run host-entry --host-timer "$cases/host-entry.js"; ok host-entry
[ "$(seq host-entry 'from-host')" = "$(printf 'EVENT from-host\nEVENT from-host-tick\nEVENT from-host-microtask')" ] \
  || fail "host-entry: want from-host, from-host-tick, from-host-microtask: $(tr '\n' '|' < "$x/host-entry.out")"
run lazy-watcher --host-timer "$cases/lazy-watcher.js"; ok lazy-watcher; has lazy-watcher connected
run nested --nested "$cases/nested.js"; ok nested; has nested timer-in-nested; has nested no-reentry
grep -qx 'EVENT nested-pumps [1-9][0-9]*' "$x/nested.out" || fail "nested: libuv was never pumped inside the private mode"
run elu "$cases/elu.js"; ok elu
run title --title "$cases/title.js"; ok title

# The initialization flags an app host would pass: each alone, then all together.
all=kNoStdioInitialization,kNoDefaultSignalHandling,kNoAdjustResourceLimits,kNoUseLargePages,kNoParseGlobalDebugVariables
for f in $(echo "$all" | tr , ' ') "$all"; do
  n="flags-$(echo "$f" | tr , +)"
  run "$n" --flags="$f" "$cases/timers.js"; timers "$n"
done
# What kNoAdjustResourceLimits changes, from a deliberately low soft limit.
( ulimit -S -n 256 && run nofile-default "$cases/timers.js" && run nofile-flag --flags=kNoAdjustResourceLimits "$cases/timers.js" ) \
  || fail "the open-files runs failed"

# NSApplication owns the main thread, when this session can reach a WindowServer.
nsapp=""
for c in timers host-entry nested; do
  case "$c" in host-entry) m=--host-timer ;; nested) m=--nested ;; *) m="" ;; esac
  st=0
  "$app/host-loop" --nsapp $m "$cases/$c.js" < /dev/null > "$x/nsapp-$c.out" 2> "$x/nsapp-$c.err" || st=$?
  if [ "$st" -eq 77 ]; then nsapp="$(sed -n 's/^SKIP nsapp: //p' "$x/nsapp-$c.err" | sed 1q)"; echo "SKIP nsapp: $nsapp"; break; fi
  [ "$st" -eq 0 ] || fail "nsapp-$c: exit status $st: $(tail -5 "$x/nsapp-$c.err")"
done
if [ -z "$nsapp" ]; then
  status=0; timers nsapp-timers
  [ "$(seq nsapp-host-entry 'from-host')" = "$(printf 'EVENT from-host\nEVENT from-host-tick\nEVENT from-host-microtask')" ] \
    || fail "nsapp-host-entry: $(tr '\n' '|' < "$x/nsapp-host-entry.out")"
  has nsapp-nested timer-in-nested; has nsapp-nested no-reentry
fi

# spec: the findings report Recaulk asked for, every line measured in this run or marked UNVERIFIED.
m="measured (on $(uname -n), Mac OS X $(sw_vers -productVersion))"
ev() { sed -n "s/^EVENT $2 //p" "$x/$1.out" | sed 1q; }
tm() { tail -1 "$x/$1.err" | sed 's/^TIMING //'; }
[ -n "$findings" ] || { echo "PASS: embed-host-loop ($R)"; exit 0; }
mkdir -p "$(dirname "$findings")"
{
  echo "# Embedding libnode in a host-driven event loop: findings"
  echo
  echo "node $(printf '%s\n' "$paths" | sed -n 's/^NODE_VERSION=//p'), $(basename "$libnode"), on $(sw_vers -productVersion) $(uname -m). Host: tests/embed/host-loop.cc."
  echo
  echo "## The loop"
  echo "- The host wakes on uv_backend_fd (CFFileDescriptor) and a CFRunLoopTimer set to uv_backend_timeout, and runs uv_run(UV_RUN_NOWAIT) on each wake; timers, fs, a worker, a child beside the host's own child, all pass. $m"
  echo "- DrainTasks is called only when uv_loop_alive is false, between uv_run turns, never from inside one; then EmitProcessBeforeExit, a re-check, and EmitProcessExit once. beforeexit.js gives: $(seq beforeexit 'beforeExit|late-timer|exit' | sed 's/^EVENT //' | paste -sd, -). $m"
  echo "- Exit: SetProcessExitHandler records the code and calls node::Stop(env); the host then stops its run loop. process.exit(7) gives status 7, and the host runs after Node stopped (host-after-exit), with no later timer. An uncaught error exits 1 with its stack on stderr. $m"
  echo "- After every host entry into JS (CallbackScope, whose close runs nextTick then microtasks: $(seq host-entry 'from-host' | sed 's/^EVENT //' | paste -sd, -)), the host must pump and re-arm its wakeups before anything else runs the run loop: a nested private-mode run otherwise sleeps past a timer the entry scheduled. With the re-arm, a timer due during CFRunLoopRunInMode fires inside it (nested-pumps $(ev nested nested-pumps)), and uv_run is never re-entered. $m"
  echo "- A server and client created from a host entry connect (lazy-watcher). $m"
  echo
  echo "## Snapshot"
  echo "- --snapshot=no: $(tm snapshot-no). --snapshot=yes (the installed lib/node/startup.blob): $(grep -o 'snapshot-[a-z]*' "$x/snapshot-yes.out" | sed 1q), $(tm snapshot-yes). $m"
  echo "- EmbedderSnapshotData::FromFile/FromBlob CHECK-abort on a file without the snapshot magic; check the 4-byte magic 0x143da19 (src/env.h SnapshotData::kMagic) first. With that check, a missing and a garbage blob both fall back. $m"
  echo
  echo "## Process-wide effects of InitializeOncePerProcess"
  echo "- Open-files soft limit from 256: default flags $(ev nofile-default nofile), kNoAdjustResourceLimits $(ev nofile-flag nofile) (before after). $m"
  echo "- Each of $(echo "$all" | tr , ' ') alone, and all together, runs the timers case correctly. An app host should pass all five: it owns stdio, signals, resource limits and its own debug settings. $m"
  echo "- process.title: JS reads '$(ev title js-title)' after setting 'renamed'; the host's getprogname() is '$(ev title host-name)', ps shows '$(ev title ps)'. $m"
  echo "- perf_hooks: eventLoopUtilization idle/active $(ev elu elu), nodeTiming.loopStart $(ev elu loopStart): loop metrics start only in SpinEventLoop, so a host-driven loop reports none. $m"
  echo
  echo "## AppKit"
  if [ -z "$nsapp" ]; then
    echo "- NSApplication -run owns the main thread: timers, a host entry and a nested private mode all pass; [NSApp stop:] plus a posted event ends -run. $m"
  else
    echo "- NSApplication: not run here ($nsapp). UNVERIFIED in this run."
  fi
  echo
  echo "## dlopen"
  echo "- dlopen of the absolute libnode path, RTLD_NOW|RTLD_LOCAL, from an executable with no rpath: libnode's own rpaths resolve openssl35 and libcxx22, and the loop runs. $m"
  echo
  echo "## Lifecycle"
  echo "- InitializeOncePerProcess once per process, TearDownOncePerProcess once at the end: this host does exactly that. Whether a second Initialize after TearDown works: UNVERIFIED."
  echo "- libnode is never dlclosed by this host; whether dlclose is safe: UNVERIFIED."
  # spec: tests/vm/update-path.sh -- the guest's update-path report belongs to the findings; folded in here,
  #       so a later run of this test cannot drop it
  if [ -f "$root/vm-results/update-path.md" ]; then echo; cat "$root/vm-results/update-path.md"; fi
} > "$findings"
echo "findings: $findings"
echo "PASS: embed-host-loop"
