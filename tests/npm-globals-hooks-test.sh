#!/bin/sh
# platform: host-agnostic
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
fail() { echo "FAIL: $*"; exit 1; }
x="$(mktemp -d "${TMPDIR:-/tmp}/npm-globals-hooks-test.XXXXXX")"; trap 'rm -rf "$x"' EXIT
R="$x/Install Volume"; P=/usr/local/mavergreen/node99; T="$R$P"
mkdir -p "$R/usr/local/bin"
printf '#!/bin/sh\necho "helper $*" >> "%s/log"\n' "$x" > "$R/usr/local/bin/mavergreen"; chmod +x "$R/usr/local/bin/mavergreen"

fresh_tree() {  # $1 = version marker for the bundled npm/corepack
  mkdir -p "$T/bin" "$T/lib/node_modules/npm" "$T/lib/node_modules/corepack"
  echo "$1" > "$T/lib/node_modules/npm/VERSION"; echo "$1" > "$T/lib/node_modules/corepack/VERSION"
  : > "$T/bin/node"; : > "$T/bin/npm"
}
fresh_tree old
mkdir -p "$T/lib/node_modules/left-pad" "$T/lib/node_modules/@scope/pkg"
: > "$T/lib/node_modules/left-pad/cli.js"; : > "$T/lib/node_modules/@scope/pkg/bin.js"
ln -s ../lib/node_modules/left-pad/cli.js "$T/bin/left-pad"
ln -s ../lib/node_modules/@scope/pkg/bin.js "$T/bin/scopecmd"
mkdir -p "$x/dev/linked-pkg"; : > "$x/dev/linked-pkg/cli.js"
ln -s "../../../../../../../dev/linked-pkg" "$T/lib/node_modules/linked-pkg"
[ -f "$T/lib/node_modules/linked-pkg/cli.js" ] || fail "test setup: the npm-link symlink does not resolve"
ln -s ../lib/node_modules/corepack/dist/yarn.js "$T/bin/yarn"

sh "$root/build/hooks.sh" preinstall "$P" node99 > "$x/pre.sh" || fail "could not render the preinstall hook"
sh "$root/build/hooks.sh" postinstall "$P" node99 > "$x/post.sh" || fail "could not render the postinstall hook"
sh -n "$x/pre.sh" && sh -n "$x/post.sh" || fail "a rendered hook does not parse"
grep -Eq '(^|[^_])exit|set -e' "$x/pre.sh" "$x/post.sh" && fail "a hook may contain no exit and no set -e (stage_product's rule)"

: > "$x/log"
ROOT="$R" sh "$x/pre.sh" || fail "the preinstall hook failed -- that would stop the upgrade"
rm -rf "$T"; fresh_tree new
ROOT="$R" sh "$x/post.sh" || fail "the postinstall hook failed"

[ -f "$T/lib/node_modules/left-pad/cli.js" ] || fail "global left-pad did not survive the upgrade"
[ -f "$T/lib/node_modules/@scope/pkg/bin.js" ] || fail "scoped global @scope/pkg did not survive the upgrade"
[ -e "$T/bin/left-pad" ] && [ -e "$T/bin/scopecmd" ] || fail "global commands' bin links did not survive (or dangle)"
[ -L "$T/lib/node_modules/linked-pkg" ] && [ -f "$T/lib/node_modules/linked-pkg/cli.js" ] \
  || fail "an npm-linked global (a relative symlink that dangles while stashed) did not survive"
[ -L "$T/bin/yarn" ] || fail "corepack's yarn shim link did not survive the upgrade"
[ "$(cat "$T/lib/node_modules/npm/VERSION")" = new ] || fail "the upgrade's own npm was replaced by the stashed old one"
[ "$(cat "$T/lib/node_modules/corepack/VERSION")" = new ] || fail "the upgrade's own corepack was replaced"
[ ! -e "$R/usr/local/mavergreen/var/node99/npm-globals" ] || fail "the stash was left behind after a clean restore"
grep -qx "helper --root $R link node99" "$x/log" || fail "postinstall did not relink node99, so restored commands miss PATH: $(cat "$x/log")"

rm -rf "$T"; fresh_tree again
mkdir -p "$T/lib/node_modules/left-pad"; : > "$T/lib/node_modules/left-pad/cli.js"
rm -rf "$R/usr/local/mavergreen/var"; mkdir -p "$R/usr/local/mavergreen"; : > "$R/usr/local/mavergreen/var"
if ROOT="$R" sh "$x/pre.sh" 2>/dev/null; then
  fail "the preinstall hook succeeded although it could not stash the globals -- the upgrade would delete them"
fi
[ -f "$T/lib/node_modules/left-pad/cli.js" ] || fail "a failed stash must leave the globals in place"
rm -f "$R/usr/local/mavergreen/var"

rm -rf "$T"; fresh_tree first; : > "$x/log"
ROOT="$R" sh "$x/pre.sh" && ROOT="$R" sh "$x/post.sh" || fail "hooks failed on a first install with no globals"

# spec: build/hooks.sh -- a tree that lists what it shipped keeps exactly that; everything else is the user's
S="$R/usr/local/mavergreen/var/node99/npm-globals"
listed_tree() {  # $1 = version marker; ships npm, corepack, node and the wrappers, and lists them
  rm -rf "$T"; fresh_tree "$1"; : > "$T/bin/npx"; : > "$T/bin/corepack"
  mkdir -p "$T/libexec/mavergreen"
  ( cd "$T" && find lib/node_modules bin -mindepth 1 -maxdepth 1 | LC_ALL=C sort ) > "$T/libexec/mavergreen/shipped.txt"
}
listed_tree old
mkdir -p "$T/lib/node_modules/left-pad"; : > "$T/lib/node_modules/left-pad/cli.js"
printf '#!/bin/sh\n' > "$T/bin/my-script"
ln -s /elsewhere/tool "$T/bin/abs-link"
ROOT="$R" sh "$x/pre.sh" || fail "preinstall failed on a listed tree"
[ -f "$S/lib/node_modules/left-pad/cli.js" ] && [ -f "$S/bin/my-script" ] && [ -L "$S/bin/abs-link" ] \
  || fail "a listed tree's unlisted entries, a plain bin/ file and a bin/ link anywhere included, were not all stashed"
[ -d "$T/lib/node_modules/npm" ] && [ -f "$T/bin/npx" ] || fail "preinstall stashed what the tree shipped"
[ ! -e "$S/lib/node_modules/npm" ] && [ ! -e "$S/bin/node" ] || fail "the stash holds a shipped entry"
listed_tree new
ROOT="$R" sh "$x/post.sh" || fail "postinstall failed after a listed tree"
[ -f "$T/lib/node_modules/left-pad/cli.js" ] && [ -f "$T/bin/my-script" ] && [ -L "$T/bin/abs-link" ] \
  || fail "a listed tree's user entries did not come back"
[ ! -e "$S" ] || fail "the stash was left behind after a clean restore of a listed tree"

# spec: build/hooks.sh -- restore only where the new tree has nothing by that name; the rest stays stashed
listed_tree old
mkdir -p "$T/lib/node_modules/left-pad"; echo mine > "$T/lib/node_modules/left-pad/cli.js"
ROOT="$R" sh "$x/pre.sh" || fail "preinstall failed before a release that ships the same name"
listed_tree new; mkdir -p "$T/lib/node_modules/left-pad"; echo shipped > "$T/lib/node_modules/left-pad/cli.js"
rc=0; err="$(ROOT="$R" sh "$x/post.sh" 2>&1)" || rc=$?
[ "$rc" -eq 0 ] || fail "postinstall failed when the new tree ships a stashed name: $err"
case "$err" in *"lib/node_modules/left-pad: this release ships one; yours is in "*npm-superseded*) ;; *) fail "postinstall did not say where the shadowed entry went: $err" ;; esac
[ "$(cat "$T/lib/node_modules/left-pad/cli.js")" = shipped ] || fail "a stashed entry replaced one the new tree ships"
set -- "$R/usr/local/mavergreen/var/node99/npm-superseded"/*/lib/node_modules/left-pad/cli.js
[ -f "$1" ] && [ "$(cat "$1")" = mine ] || fail "a stashed entry the new tree shadows was not kept under npm-superseded"
[ ! -e "$S" ] || fail "the stash is not empty after a restore that shadowed an entry"
# spec: build/hooks.sh -- so the next upgrade is not refused on the shadowed name
ROOT="$R" sh "$x/pre.sh" || fail "the upgrade after a shadowed restore was refused"
listed_tree newer; mkdir -p "$T/lib/node_modules/left-pad"; echo shipped > "$T/lib/node_modules/left-pad/cli.js"
ROOT="$R" sh "$x/post.sh" 2>/dev/null || fail "postinstall failed on the upgrade after a shadowed restore"
[ ! -e "$S" ] || fail "the stash is not empty after the upgrade that followed a shadowed restore"
rm -rf "$R/usr/local/mavergreen/var"

# spec: build/hooks.sh -- an entry already in the stash stops the upgrade before anything moves
listed_tree old
mkdir -p "$T/lib/node_modules/left-pad" "$T/lib/node_modules/is-odd"
echo mine-now > "$T/lib/node_modules/left-pad/cli.js"; : > "$T/lib/node_modules/is-odd/index.js"
mkdir -p "$S/lib/node_modules/left-pad"; echo mine-before > "$S/lib/node_modules/left-pad/cli.js"
rc=0; err="$(ROOT="$R" sh "$x/pre.sh" 2>&1)" || rc=$?
[ "$rc" -ne 0 ] || fail "preinstall succeeded although the stash already held left-pad -- the upgrade would delete one copy"
case "$err" in *"$S/lib/node_modules/left-pad is already there"*) ;; *) fail "the refusal does not name the conflict: $err" ;; esac
[ "$(cat "$T/lib/node_modules/left-pad/cli.js")" = mine-now ] && [ -f "$T/lib/node_modules/is-odd/index.js" ] \
  || fail "a refused preinstall moved something out of the tree"
[ "$(cat "$S/lib/node_modules/left-pad/cli.js")" = mine-before ] || fail "a refused preinstall changed the stash"
[ ! -e "$S/lib/node_modules/is-odd" ] || fail "a refused preinstall stashed a non-conflicting entry"
rm -rf "$R/usr/local/mavergreen/var"

# spec: build/hooks.sh -- the same refusal for a tree without the list
rm -rf "$T"; fresh_tree old
mkdir -p "$T/lib/node_modules/left-pad"; : > "$T/lib/node_modules/left-pad/cli.js"
mkdir -p "$S/lib/node_modules/left-pad"
if ROOT="$R" sh "$x/pre.sh" 2>/dev/null; then fail "an unlisted tree's conflict did not stop the upgrade"; fi
[ -f "$T/lib/node_modules/left-pad/cli.js" ] || fail "an unlisted tree's refused preinstall moved left-pad"
rm -rf "$R/usr/local/mavergreen/var"

# spec: build/hooks.sh -- a move that fails stops the upgrade
if [ "$(id -u)" -ne 0 ]; then
  listed_tree old
  mkdir -p "$T/lib/node_modules/left-pad"; : > "$T/lib/node_modules/left-pad/cli.js"
  mkdir -p "$S/lib/node_modules" "$S/bin"; chmod 555 "$S/lib/node_modules"
  rc=0; err="$(ROOT="$R" sh "$x/pre.sh" 2>&1)" || rc=$?
  chmod 755 "$S/lib/node_modules"
  [ "$rc" -ne 0 ] || fail "preinstall succeeded although moving left-pad failed"
  case "$err" in *"could not move"*left-pad*) ;; *) fail "the failure does not name the move: $err" ;; esac
  [ -f "$T/lib/node_modules/left-pad/cli.js" ] || fail "a failed move lost left-pad"
  rm -rf "$R/usr/local/mavergreen/var"
fi
echo "PASS: npm-globals-hooks"
