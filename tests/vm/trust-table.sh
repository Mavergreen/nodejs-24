#!/bin/sh
# platform: macOS-only -- runs the installed node against a relocated copy of the installed openssl35
#   usage: sh tests/vm/trust-table.sh [NODE [OPENSSL35 [TRUST_CASES]]]
#          node against ca-certs' consumer table (CONSUMER.md, formats `mavergreen-trust 1` and `2`). NODE is
#          the installed node (default /usr/local/mavergreen/node24/bin/node), OPENSSL35 the installed
#          openssl35 tree, TRUST_CASES the installed table (ca-certs' share/ca-certs/trust-cases).
#          In a disposable copy of openssl35's bin, lib and etc at $W/openssl35, with every DYLD_*,
#          OPENSSL_*, SSL_CERT_* and NODE_* variable unset, libcrypto reads the trust at $W/ca-certs
#          (openssl35's patches 0002 and 0004: the relocated tree's sibling). For each consumer row,
#          $W/ca-certs/var/trust/system/current names a copy of its outputs/ ($STORE; mode 000 for
#          unreadable=outputs, not run as root), and tests/fixtures/trust-case-verdict.js gives node's
#          verdict on its chain.pem. Every row must give its expect/reason and its expect-stderr.
#          Verdicts: verified is accept; CERT_REJECTED is denied (openssl35 names the deny); UNSPECIFIED with
#          one stderr line is store-broken (openssl35's broken store); a missing issuer is untrusted.
# spec: shipyard QUEUE 286 ruling (A') -- node's own verdict on every row, by a keyless loopback handshake
set -eu
R="$(cd "$(dirname "$0")/../.." && pwd)"
fail() { echo "FAIL: trust-table: $1"; exit 1; }
NODE="${1:-/usr/local/mavergreen/node24/bin/node}"
P="${2:-/usr/local/mavergreen/openssl35}"
TC="${3:-/usr/local/mavergreen/ca-certs/share/ca-certs/trust-cases}"
[ -x "$NODE" ] || fail "no node at $NODE"
[ -d "$P/lib" ] || fail "no openssl35 tree at $P"
[ -d "$TC/consumer" ] || fail "no consumer table at $TC (ca-certs is a runtime require)"
P="$(cd "$P" && pwd -P)"; TC="$(cd "$TC" && pwd -P)"
PROBE="$R/tests/fixtures/trust-case-verdict.js"

for v in $(env | sed -n -e 's/^\(DYLD_[A-Za-z0-9_]*\)=.*/\1/p' -e 's/^\(OPENSSL_[A-Za-z0-9_]*\)=.*/\1/p' \
  -e 's/^\(NODE_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset SSL_CERT_FILE SSL_CERT_DIR || :

W="$(mktemp -d "${TMPDIR:-/tmp}/trust-table.XXXXXX")"
cleanup() { chmod -R u+rwx "$W" 2> /dev/null || :; rm -rf "$W"; }
trap cleanup EXIT HUP INT TERM
W="$(cd "$W" && pwd -P)"
C="$W/openssl35"
mkdir -p "$C" "$W/ca-certs/var/trust/system" "$W/stores" || fail "cannot create $W"
for d in bin lib etc; do cp -R "$P/$d" "$C/$d" || fail "cannot copy $P/$d"; done
# spec: openssl35 patches/0004 and 0002 -- the copy, and the sibling ca-certs it reads, are used only
#       when no one else can write them, whatever umask this runs under.
chmod -R go-w "$C" "$W/ca-certs" || fail "cannot chmod $W"
# platform: node links libcrypto by an absolute rpath, and the guest has no install_name_tool to
#   rewrite it in a copy. DYLD_LIBRARY_PATH loads the copy's libcrypto instead; relocation keys on the
#   loaded file's path, not on how dyld found it, and it overrides no trust (openssl35's ruling).
L="$C/lib"
got="$(DYLD_LIBRARY_PATH="$L" "$C/bin/openssl" version -d)" || fail "the copy's openssl does not run"
[ "$got" = "OPENSSLDIR: \"$C/etc/ssl\"" ] || fail "the copy did not relocate: $got"

n=0
store() { # OUTPUTS: a fresh copy of OUTPUTS as the system build current names; sets STORE
  n=$((n + 1))
  cp -R "$1" "$W/stores/$n" || fail "cannot copy $1"
  STORE="$W/stores/$n"
  ln -sfn "$STORE" "$W/ca-certs/var/trust/system/current"
}
verdict() { # CHAIN: node's verdict in $GOT, its stderr in $W/err
  st=0; GOT="$(DYLD_LIBRARY_PATH="$L" "$NODE" "$PROBE" "$1" 2> "$W/err")" || st=$?
  [ "$st" = 0 ] || fail "the probe failed (exit $st) on $1: $(cat "$W/err")"
}
key() { sed -n "s/^$2=//p" "$1/case" | sed -n 1p; }
lines() { wc -l < "$W/err" | tr -d ' '; }

# The negative control: with no anchor, verification ran and refused, so a later verdict is not a stall.
store "$TC/consumer/010-no-anchor-untrusted/outputs"
verdict "$TC/consumer/010-no-anchor-untrusted/chain.pem"
case "$GOT" in
  UNABLE_TO_VERIFY_LEAF_SIGNATURE | UNABLE_TO_GET_ISSUER_CERT_LOCALLY) echo "ok: control: no anchor gives $GOT" ;;
  *) fail "control: no anchor gave '$GOT', not a missing issuer (stderr: $(cat "$W/err"))" ;;
esac

ran=0; bad=0
miss() { echo "FAIL: trust-table: $1"; bad=$((bad + 1)); }
for d in "$TC"/consumer/*/; do
  d="${d%/}"; name="$(basename "$d")"
  want="$(key "$d" expect)"; [ "$want" = accept ] || want="$(key "$d" reason)"
  es="$(key "$d" expect-stderr)"
  store "$d/outputs"
  if [ "$(key "$d" unreadable)" = outputs ]; then
    [ "$(id -u)" != 0 ] || { echo "not run (root): $name"; continue; }
    chmod 000 "$STORE"
  fi
  verdict "$d/chain.pem"
  chmod 755 "$STORE"
  case "$GOT" in
    verified) is=accept ;;
    CERT_REJECTED) is=denied ;;
    UNSPECIFIED) is=store-broken ;;
    UNABLE_TO_VERIFY_LEAF_SIGNATURE | UNABLE_TO_GET_ISSUER_CERT_LOCALLY | UNABLE_TO_GET_ISSUER_CERT \
      | SELF_SIGNED_CERT_IN_CHAIN | DEPTH_ZERO_SELF_SIGNED_CERT) is=untrusted ;;
    *) is="no verdict" ;;
  esac
  ran=$((ran + 1))
  [ "$is" = "$want" ] || { miss "$name: node gave $GOT ($is), not $want (stderr: $(cat "$W/err"))"; continue; }
  es="$(printf '%s\n' "$es" | sed "s|\\\$STORE|$STORE|")"
  case "$es" in
    empty) [ ! -s "$W/err" ] || { miss "$name: expected no stderr, got: $(cat "$W/err")"; continue; } ;;
    contains:*)
      [ "$(lines)" = 1 ] || { miss "$name: expected one stderr line, got: $(cat "$W/err")"; continue; }
      grep -qF "${es#contains:}" "$W/err" || { miss "$name: stderr does not name '${es#contains:}': $(cat "$W/err")"; continue; } ;;
    *) miss "$name: unknown expect-stderr '$es'"; continue ;;
  esac
  echo "ok: $name ($GOT)"
done
[ "$ran" -ge 17 ] || fail "only $ran consumer rows ran"
[ "$bad" = 0 ] || fail "$bad of $ran consumer rows gave the wrong verdict"
echo "trust-table: ok ($ran rows)"
