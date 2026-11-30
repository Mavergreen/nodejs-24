#!/bin/sh
# platform: host-agnostic
# build/fetch-clang22.sh hands shipyard's fetch_clang22.sh the components/clang22 pin, prints the prefix it
# gives, leaves its SDKs to it, and refuses a prefix lacking a tool or library the Node build uses.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fail() { echo "FAIL: $1"; exit 1; }
t="$(mktemp -d "${TMPDIR:-/tmp}/node-clang22-test.XXXXXX")"; trap 'rm -rf "$t"' EXIT INT TERM
mkdir -p "$t/sy" "$t/cl/bin" "$t/cl/lib"
for b in clang clang++ ld64.lld ld.lld llvm-ar llvm-ranlib llvm-nm llvm-strip llvm-lipo llvm-install-name-tool llvm-otool llvm-strings; do
  printf '#!/bin/sh\nexit 0\n' > "$t/cl/bin/$b"; chmod +x "$t/cl/bin/$b"
done
: > "$t/cl/lib/libc++.a"; : > "$t/cl/lib/librecaulk.a"
printf '#!/bin/sh\nprintf "%%s\\n" "$1" > "$CALLS"; printf "%%s\\n" "$PREFIX"\n' > "$t/sy/fetch_clang22.sh"
printf '#!/bin/sh\necho "setup-sdk must not run: shipyard wires the SDKs" >&2; exit 1\n' > "$t/cl/bin/setup-sdk"; chmod +x "$t/cl/bin/setup-sdk"
export CALLS="$t/calls" PREFIX="$t/cl" SHIPYARD_SCRIPTS="$t/sy"
[ "$(sh "$ROOT/build/fetch-clang22.sh")" = "$t/cl" ] || fail "fetch-clang22.sh must print the prefix shipyard's fetch_clang22.sh gives, and leave its SDKs to it"
[ "$(cd "$(cat "$CALLS")" && pwd -P)" = "$(cd "$ROOT/components/clang22" && pwd -P)" ] || fail "fetch-clang22.sh must hand shipyard the components/clang22 pin (calls: $(cat "$CALLS"))"
for missing in bin/llvm-install-name-tool bin/ld.lld lib/librecaulk.a; do
  mv "$t/cl/$missing" "$t/held"
  if out="$(sh "$ROOT/build/fetch-clang22.sh" 2>&1)"; then fail "a prefix lacking $missing must be refused"; fi
  printf '%s\n' "$out" | grep -q "$missing" || fail "the refusal must name $missing (got: $out)"
  mv "$t/held" "$t/cl/$missing"
done
echo "PASS: fetch-clang22"
