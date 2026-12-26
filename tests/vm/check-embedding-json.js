// platform: macOS-only -- run by tests/vm/run.sh with the installed node.
//   usage: node check-embedding-json.js PREFIX RELEASE [LIBCXX22_PREFIX]
//          Checks every key of PREFIX/share/node/embedding.json against the node running it, the files under
//          PREFIX, this Mac and the installed libcxx22 (default /usr/local/mavergreen/libcxx22). Exits 1
//          naming the first disagreement.
// spec: .superpowers/specs/2026-12-24-libnode-design.md "embedding.json" -- the 10.9 acceptance job checks
//       each value against the installed bin/node and libnode; schema 1's keys are all present (README "Our promise").
'use strict';
const fs = require('fs'), path = require('path'), { execFileSync } = require('child_process');
const [prefix, release, cxx = '/usr/local/mavergreen/libcxx22'] = process.argv.slice(2);
const fail = (m) => { console.error(`FAIL: embedding.json ${m}`); process.exit(1); };
const j = JSON.parse(fs.readFileSync(path.join(prefix, 'share/node/embedding.json'), 'utf8'));
const keys = ['schema', 'release', 'node_version', 'module_version', 'napi_version', 'arch', 'min_macos',
  'dylib', 'install_name', 'startup_snapshot', 'headers', 'cxx_runtime', 'defines', 'cxxflags'];
// spec: README "Our promise" -- schema 1 is additive: every key below stays, and a reader ignores any other.
const absent = keys.filter((k) => !(k in j));
if (absent.length) fail(`lacks keys [${absent.join(' ')}]`);
const eq = { schema: 1, release, node_version: process.versions.node,
  module_version: Number(process.versions.modules), napi_version: Number(process.versions.napi),
  arch: { x64: 'x86_64', arm64: 'arm64' }[process.arch], min_macos: '10.9',
  dylib: `lib/libnode.${process.versions.modules}.dylib`, install_name: `@rpath/libnode.${process.versions.modules}.dylib`,
  startup_snapshot: 'lib/node/startup.blob', headers: 'include/node' };
for (const k in eq) if (j[k] !== eq[k]) fail(`${k} is ${JSON.stringify(j[k])}, want ${JSON.stringify(eq[k])}`);
for (const k of ['dylib', 'headers', 'startup_snapshot'])
  if (!fs.existsSync(path.join(prefix, j[k]))) fail(`${k} names ${j[k]}, absent in ${prefix}`);
if (!fs.existsSync(path.join(prefix, j.headers, 'node.h'))) fail(`headers ${j.headers} holds no node.h`);
for (const k of ['defines', 'cxxflags'])
  if (!Array.isArray(j[k]) || !j[k].length || j[k].some((s) => typeof s !== 'string' || !s)) fail(`${k} is not a list of flags`);
const rt = j.cxx_runtime;
if (!rt || typeof rt.min_version !== 'string' || rt.product !== 'libcxx22')
  fail(`cxx_runtime is ${JSON.stringify(rt)}, want { product: "libcxx22", min_version }`);
const have = execFileSync('/usr/libexec/PlistBuddy', ['-c', 'Print :version', path.join(cxx, 'mavergreen.plist')]).toString().trim();
const parts = (v) => v.split(/[^0-9]+/).filter(Boolean).map(Number);
const cmp = (a, b) => { const x = parts(a), y = parts(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) - (y[i] || 0);
  return 0; };
if (cmp(have, rt.min_version) < 0) fail(`cxx_runtime wants libcxx22 ${rt.min_version}, but ${have} is installed`);
console.log(`embedding.json agrees with the installed node, libnode and libcxx22 ${have}`);
