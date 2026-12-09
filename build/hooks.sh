#!/bin/sh
# platform: host-agnostic
#   usage: sh build/hooks.sh <preinstall|postinstall> <prefix> <product>
#          Prints this product's hook body for stage_product.sh --preinstall-hook/--postinstall-hook, for
#          the user's npm global packages. Every tree lists what it shipped, one path relative to <prefix>
#          a line, in libexec/mavergreen/shipped.txt (build/package.sh writes it). preinstall stashes each
#          entry of the installed tree's lib/node_modules and bin/ that its list does not name under
#          var/<product>/npm-globals, which survives the upgrade's removal of the tree, and stops the
#          upgrade, before moving anything, if the stash already holds one of those names (an upgrade that
#          did not finish), or afterwards if a move fails. A tree without the list predates it: it stashes
#          what that tree did not ship, every lib/node_modules entry but npm and corepack and every bin/
#          link into lib/node_modules but npm, npx and corepack. postinstall puts each back where the new
#          tree has nothing by that name, and moves one the new tree shadows to
#          var/<product>/npm-superseded/<UTC time>/, saying so, so the stash ends empty; it relinks the product, and (boot volume only) generates the
#          startup snapshot. Hooks see Installer's target volume as $ROOT.
set -eu
kind="${1:?usage: hooks.sh <preinstall|postinstall> <prefix> <product>}"; prefix="${2:?prefix}"; product="${3:?product}"
cat <<HEAD
_tree="\$ROOT$prefix"
_var="\$ROOT/usr/local/mavergreen/var/$product"
_stash="\$ROOT/usr/local/mavergreen/var/$product/npm-globals"
_list="\$_tree/libexec/mavergreen/shipped.txt"
HEAD
case "$kind" in
  preinstall) cat <<'PRE'
_rc=0
_keep() {
  if [ -f "$_list" ]; then
    grep -q -x -F "$1" "$_list"
  else
    case "$1" in
      lib/node_modules/npm|lib/node_modules/corepack|bin/npm|bin/npx|bin/corepack) return 0 ;;
      lib/node_modules/*) return 1 ;;
    esac
    [ -L "$_tree/$1" ] || return 0
    case "$(readlink "$_tree/$1")" in ../lib/node_modules/*) return 1 ;; esac
    return 0
  fi
}
if [ -d "$_tree/lib/node_modules" ] || [ -d "$_tree/bin" ]; then
  for _pass in check move; do
    [ "$_rc" -eq 0 ] || break
    [ "$_pass" = check ] || mkdir -p "$_stash/lib/node_modules" "$_stash/bin" || { _rc=1; break; }
    for _d in lib/node_modules bin; do
      for _e in "$_tree/$_d"/* "$_tree/$_d"/.[!.]*; do
        [ -e "$_e" ] || [ -L "$_e" ] || continue
        _rel="$_d/${_e##*/}"
        _keep "$_rel" && continue
        if [ "$_pass" = check ]; then
          if [ -e "$_stash/$_rel" ] || [ -L "$_stash/$_rel" ]; then
            echo "$_stash/$_rel is already there, from an upgrade that did not finish; move it back to $_tree/$_d or away, then run the installer again" >&2
            _rc=1
          fi
        else
          mv "$_e" "$_stash/$_rel" || { echo "could not move $_e to $_stash/$_rel" >&2; _rc=1; }
        fi
      done
    done
  done
  [ "$_rc" -eq 0 ] || echo "npm globals in $_tree could not all be saved under $_stash; stopping so the upgrade cannot delete them" >&2
fi
[ "$_rc" -eq 0 ]
PRE
  ;;
  postinstall) cat <<'POST'
if [ -d "$_stash" ]; then
  _sup="$_var/npm-superseded/$(date -u +%Y%m%dT%H%M%SZ)"
  _n=1; _sb="$_sup"
  while [ -e "$_sup" ] || [ -L "$_sup" ]; do _n=$((_n+1)); _sup="$_sb.$_n"; done
  for _d in lib/node_modules bin; do
    for _e in "$_stash/$_d"/* "$_stash/$_d"/.[!.]*; do
      [ -e "$_e" ] || [ -L "$_e" ] || continue
      if [ -e "$_tree/$_d/${_e##*/}" ] || [ -L "$_tree/$_d/${_e##*/}" ]; then
        mkdir -p "$_sup/$_d" && mv "$_e" "$_sup/$_d/" \
          && echo "$_d/${_e##*/}: this release ships one; yours is in $_sup/$_d" >&2
      else
        mv "$_e" "$_tree/$_d/"
      fi
    done
    rmdir "$_stash/$_d" 2>/dev/null || true
  done
  rmdir "$_stash/lib" "$_stash" 2>/dev/null || true
POST
  printf '  if [ -n "$ROOT" ]; then "$ROOT/usr/local/bin/mavergreen" --root "$ROOT" link %s; else /usr/local/bin/mavergreen link %s; fi >/dev/null \\\n    || echo "%s: restored npm globals are not all on PATH (see above)" >&2\nfi\n' "$product" "$product" "$product"
  printf 'if [ -z "$ROOT" ]; then\n  %s/libexec/mavergreen/build-startup-snapshot || true\nfi\n' "$prefix"
  ;;
  *) echo "hooks.sh: unknown hook '$kind'" >&2; exit 2 ;;
esac
