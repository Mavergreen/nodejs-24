#!/bin/sh
# platform: host-agnostic
# process.config (the build's config.gypi, read as node-gyp reads it) describes a shared build, and the V8
# switches that change the embedding ABI are all off: build/embedder-flags passes their defines to embedders.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
SRC="$(sh "$root/build/paths.sh" | sed -n 's/^SRC=//p')"
[ -x "$SRC/out/Release/node" ] || { echo "not built ($SRC/out/Release/node) -- skipping"; exit 77; }
[ -f "$SRC/config.gypi" ] || { echo "FAIL: no $SRC/config.gypi"; exit 1; }
# A switch configure sets per build type sits in target_defaults' Release configuration, and one configure
# leaves alone takes common.gypi's %-default: each is read where gyp reads it.
python3 -I - "$SRC/config.gypi" "$SRC/common.gypi" <<'EOF'
import ast, re, sys
text = "".join(l for l in open(sys.argv[1]) if not l.lstrip().startswith("#"))
cfg = ast.literal_eval(text)
rel = cfg.get("target_defaults", {}).get("configurations", {}).get("Release", {})
common = open(sys.argv[2]).read()
def value(k):
    for d in (cfg["variables"], rel, rel.get("variables", {})):
        if k in d:
            return d[k]
    m = re.search(r"'%s%%':\s*(\d+)" % re.escape(k), common)
    return int(m.group(1)) if m else None
want = {"node_shared": "true", "node_target_type": "shared_library", "force_dynamic_crt": 1}
for k in ("v8_enable_pointer_compression", "v8_enable_sandbox", "v8_enable_31bit_smis_on_64bit_arch",
          "v8_enable_external_code_space", "v8_enable_direct_local", "v8_enable_v8_checks"):
    want[k] = 0
bad = ["%s is %r, want %r" % (k, value(k), w) for k, w in want.items() if value(k) != w]
if bad:
    print("FAIL: process.config: " + "; ".join(bad))
    sys.exit(1)
print("PASS: process-config")
EOF
