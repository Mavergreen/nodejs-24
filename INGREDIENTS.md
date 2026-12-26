# Ingredients

Everything baked into a `Node.js for Mavericks` release, where it is pinned, and how it auto-updates.
A Node *major* is a product; this repo ships exactly ONE major, derived from the root
`UPSTREAM_VERSION` (see `build/paths.sh`). A new Node major is a new repo, not a new file here.

| Ingredient | Pinned in | Renovate | A bump does |
|---|---|---|---|
| Node.js (line 24) | `UPSTREAM_VERSION` | ✅ capped `github-tags` on `nodejs/node` (`<25`) | fetch+verify+build a new `24.x`, cut `24.x-mavericks.1` |
| clang22 (the compiler, its libc++ and Recaulk) | `components/clang22/version`; its Linux archive's `SHA256SUMS` line in `components/clang22/linux-sha256` | ✅ `github-releases` on `Mavergreen/clang-22`; the pins bot (`.github/workflows/pins-bot.yml`) writes `linux-sha256` on Renovate's branch | fetch+verify this host's clang22 (the Linux archive, the cross pkg on a modern Mac, the native pkg on 10.9), rebuild with it, and re-cut as `-mavericks.N+1` (by the push that bumps it) |
| openssl35 (`libssl.3` and `libcrypto.3`, which `node` links and loads from the openssl35 pkg, which the pkg requires at this version or later) | `components/openssl35/version` | ✅ `github-releases` on `Mavergreen/openssl-35`, `-mavericks.N` versioning | `build/openssl35.sh` installs it at `/usr/local/mavergreen/openssl35` (shipyard's `install-products.sh`, on Linux too), node is rebuilt against it, and the push that bumps it publishes `-mavericks.N+1` |
| rcodesign (apple-codesign) | `components/rcodesign/version` | ✅ `github-releases` on `indygreg/apple-platform-rs`, verified against that release's `SHA256SUMS` | CI only: signs the guest's sandbox test fixture (`build/prepare-sandbox-fixture.sh`), never the product; does not trigger repackaging |
| llvm-project source (the Linux host's libc++) | `components/clang22/llvm-project` (`VERSION SHA256`, the release's own published digest) | ❌ **untrackable** by a bot: it must name the LLVM release clang22 is built from, which `build/host-libcxx.sh` and `tests/host-libcxx-pin-test.sh` enforce, so it moves by hand with a clang22 LLVM bump | a cross build on Linux builds libc++/libc++abi from it with clang22 for the host toolset (never shipped). Exit: clang22 shipping a Linux libc++ |
| Linux host make and CMake | the runner image (`ubuntu-latest`) | ❌ **untrackable**: runner-provided and unpinned; each release records them in `build-info-cross.txt` (`build-make`, `updater-cmake`, `updater-build-tool`) | a runner image bump changes them with no commit; make drives the build, CMake configures the updater and the host libc++. Exit: a pinned toolchain for Linux hosts, which shipyard's queue tracks |
| Acceptance-test Python | `components/test-python/version` | ✅ `github-releases` on `Mavergreen/python-315` | CI only; runs upstream tests in the Mavericks VM, does not trigger repackaging |
| ca-certs (required by the pkg, unpinned: any release; and by openssl35 and the acceptance-test Python) | unpinned: shipyard's `install-products.sh --dry-run` resolves it to its latest release in CI (a test tier may float; `--pin` would hold it) | ❌ untrackable | at runtime the user's installed ca-certs; in CI `tests/vm/fetch-test-python.sh` fetches it and the Mavericks VM installs it, with the pinned openssl35, before node and Python; a release of it changes no shipped byte |
| shipyard | `.github/workflows/*.yml` `uses: …@v1` | ✅ built-in github-actions manager | pulls new shared scripts/gate; does not change the node binary |
| GitHub Actions | `.github/workflows/*.yml` `uses:` | ✅ built-in github-actions manager | CI-only; does not change the node binary |
| Sparkle framework (updater) | shipyard's `MavericksSparkle` (fetched at configure time) | ✅ moves when shipyard's `v1` moves (CI installs `@v1`; a local build uses the installed shipyard pkg) | picked up by the next `build/updater.sh`; does not change the node binary |
| Embedder floor (the oldest node24 release Recaulk builds against) | `tests/embed/floor-release` | ❌ **untrackable** by a bot on purpose: it is the oldest nodejs-24 release whose headers Recaulk's converted apps may carry, and only a change on Recaulk's side raises it | CI only: `tests/vm/fetch-floor.sh` fetches that release through shipyard's `fetch_product_pkg.sh`, verified against its `SHA256SUMS`, and the guest runs `tests/vm/embed-floor.sh` against it (see "libnode"). A change publishes nothing. If that release is ever deleted, the fetch fails, every release run fails and nothing publishes until the floor names a release that exists. Agree it with Recaulk first |
| Updater signing key | `updater/ed25519_key.pub` (the family's single org key) | ❌ **untrackable**: a trust anchor, deliberately not auto-updated; changing it needs a bridge release | — |

Node's bundled dependencies (V8, libuv, ICU, npm, nghttp2, …) ride inside the Node tarball and are
**not** independent pins — they move only when the root `UPSTREAM_VERSION` moves.

## Build and packaging

`sh build/build.sh all` builds an `x86_64-apple-macos10.9` `node` natively on a real 10.9 box and as a
cross build on Linux (the release build) or a modern Mac. The compiler is clang22 on every host
(`build/fetch-clang22.sh`: the Linux archive, the cross pkg on a modern Mac, the native pkg on 10.9), and
its `llvm-*` tools archive, read and strip Mach-O everywhere. A cross build additionally needs Node's
`--dest-cpu=x64 --dest-os=mac --cross-compiling`. gyp then builds the tools that run during the build
(torque, mksnapshot, node_js2c, the ICU generators) in a separate host toolset, for the build machine
(`CC_host`/`CXX_host` from `build.sh host-env`). On Linux that is clang22 itself targeting the Linux host,
with libc++ built from the LLVM release clang22 is (`build/host-libcxx.sh`), libuv's and V8's Linux platform
sources (`patches/0012-linux-host-toolset.patch`) and clang22's `ld.lld`; on an Apple Silicon Mac it is
Apple's clang (a deviation, below). V8's `mksnapshot` does not
execute target code, so the snapshot it writes does not depend on the build machine. **No step of either
build runs under Rosetta.** The compatibility guard checks the target binary's floor and imports. The release workflow then
installs its own pkg in a stock Mavericks VM and checks the installed version, wrappers and startup
snapshot. It runs the matching upstream JavaScript suites, stress tests, compiled addon/Node-API/SQLite
fixtures, embedding tests, benchmark smoke tests and C++ tests against the installed Node. Python for
the guest harness is a separately pinned CI tool. Native test fixtures are cross-built using a native
host Node to drive node-gyp; preparation never executes the target Node.

`patches/0006-v8-std-hash.patch` backports V8 commit
[`65ce14d8731e`](https://github.com/v8/v8/commit/65ce14d8731e929584344a0d65d6efd2296fa797).
Its generic `std::hash` specialization conflicts with libc++ 22: files including V8's
hash header and other files can disagree on integer hashes, breaking inspector session
tracking. The backport removes that specialization and names V8's hash explicitly where
required. The upstream profiler hunk is unnecessary because this version still uses
integer keys. Remove the patch when the bundled V8 includes the fix.

There is no committed version-specific fingerprint to bless after each upstream update. Runtime
acceptance tests the current artifact on its target OS, and publish waits for that job. The VM job also
runs this repo's suite through shipyard; tests needing developer tools may skip there, while the
explicit installed-product and upstream checks must succeed.

Both builds configure `--without-node-snapshot`. Node's startup snapshot is made by running Node's
bootstrap as target code, so only an x86_64 Mac could make it, and the release build runs on Linux.
Node's configure already drops it when cross-compiling, so the native build drops it too, or
the two builds would differ. The snapshot is generated on the target instead. The pkg ships
`libexec/mavergreen/build-startup-snapshot`, and its postinstall runs it: best-effort, and only when
installing to the boot volume. It writes `lib/node/startup.blob` with `node --build-snapshot`, and
checks the blob starts node before putting it in place. `patches/0003-default-startup-snapshot.patch`
makes node load that blob wherever the embedded snapshot would have loaded, and start without it if the
blob is missing or rejected. On 10.9 hardware, `node -e 0` takes about 43 ms with the blob and about 86 ms
without. A Mac that cannot run the x86_64 node (Apple Silicon without Rosetta) simply has no blob.

`sh build/package.sh pkg` makes one floored product archive, `nodejs-<version>.pkg`:
- `dev.mavergreen.base` comes first, then one component, `dev.mavergreen.nodejs.node24`;
- that component carries node, npm, npx, corepack, headers and manpages in `/usr/local/mavergreen/node24`,
  plus the manifest (short name `node24`, group `node`, line `24`);
- the helper links `node-24`, `npm-24`, … and, for the group's selected member, the bare names;
- the install floor is 10.9.5.

The pkg also installs `node24-updater.app` in `/Library/Application Support/Mavergreen/`, with a daily
LaunchAgent, `dev.mavergreen.nodejs.node24-updatecheck`. Shipyard's `mavericks_add_updater_app` builds it
from the updater-only `CMakeLists.txt` (`sh build/updater.sh`). Its bundle id and feed
(`…/Mavergreen/nodejs-24/releases/latest/download/node24.xml`) come from shipyard's product registry. It
trusts the family's org Ed25519 key, and it ships the generic app icon on purpose
(`updater/ICON-CREDIT.txt`).

It is a single component rather than upstream's node/npm split, because `set_install_floor.sh` wraps one
component and the product tree already holds node and npm together.

npm, npx and corepack are small wrappers, not upstream's `#!/usr/bin/env node` symlinks
(`build/npm-wrapper.sh`). They exec node24's own `node` with node24's `bin` first on PATH, so npm scripts,
npx tools and node-gyp use the same Node. After a global operation run as root (`sudo npm-24 install -g …`,
or `sudo corepack-24 enable`, whose shims default to node24's own `bin`), they relink node24, so new
commands appear in the link farm (`<cmd>-24`, and `<cmd>` while node24 is selected) and removed ones
disappear. If another product already owns a command's name, the relink is refused and says so, and
node24 stays linked as before. npm and corepack themselves update with this pkg:
`npm-24 install -g npm` is refused, and npm's update notifier is off. `sudo` is needed as for any
system-wide Node.

Global packages survive upgrades. The pkg's preinstall hook stashes them (every `lib/node_modules`
entry except npm and corepack, plus their `bin/` links) in `/usr/local/mavergreen/var/node24`, and the
postinstall puts them back and relinks (`build/hooks.sh`). Uninstall removes them with the product. A
global package's own command still starts with npm's usual `#!/usr/bin/env node`, so it runs the first
`node` on PATH: the selected line in a login shell, where `/etc/paths.d` puts the link farm on PATH.
Contexts without a login shell (launchd jobs, some IDEs) should use absolute paths, as for every family
product.

## Versioning

- port

## Declared state

What a release of this repo IS, for `release-state.sh` and the nightly `reconcile.yml`: a subset of the
table above. Only a change to one of these values makes an already-published state unreleased. shipyard,
the GitHub Actions, the Sparkle framework and the updater key are left out on purpose: those three
move with every `@v1` or Actions bump and never change the `node` binary (a packaging fix they carry ships
by a manual `local_release` dispatch), and a key change is a deliberate bridge release, not a state to
reconcile.

- upstream: UPSTREAM_VERSION
- clang: components/clang22/version
- openssl35: components/openssl35/version
- libcxx22-floor: components/libcxx22/floor

## OpenSSL

`node` links openssl35's `libssl.3` and `libcrypto.3` (`--shared-openssl`) instead of Node's bundled
OpenSSL, from `/usr/local/mavergreen/openssl35`, the path the openssl35 pkg installs them at; the build
installs that pkg there first (`build/openssl35.sh`), on Linux too, so the headers, the `-L`, the rpath and
`process.config` all name the path a user has. Their IDs are `@rpath/…`, and every target executable
carries the rpath `/usr/local/mavergreen/openssl35/lib`. The pkg requires openssl35 at the pinned version
or later, so a fix to OpenSSL reaches node through an openssl35 update, and ca-certs, whose compiled
anchors and denials openssl35 reads (shipyard QUEUE 286's trust compiler). `--openssl-use-def-ca-store` makes
TLS trust OpenSSL's default store, which openssl35's libcrypto unions with the keychain and backs with
ca-certs' bundle, in place of Node's compiled-in roots. The build is `--shared` (see "libnode"), so libssl and
libcrypto are loaded by `libnode`, which carries the openssl35 rpath too.

## libnode

One `--shared` build makes `lib/libnode.<M>.dylib` (M is `NODE_MODULE_VERSION`, install name
`@rpath/libnode.<M>.dylib`, upstream's) and a `node` that links it, from the same objects and the same
`config.gypi`, so a program embedding Node gets the engine, ABI and addon compatibility `node` has.
`--enable-static` is refused beside `--shared`, and `--fully-static` was always a no-op on macOS. Every
target executable's rpaths are absolute: `/usr/local/mavergreen/node<line>/lib`, openssl35's and
libcxx22's `lib`. `patches/0014-shared-absolute-rpaths.patch` drops upstream's `@loader_path` rpaths, so
a copy of `node` (an app bundle, a test's temp dir) still loads the installed libnode, and no file beside a
binary loads first. This deviates from the family's `@loader_path` advice for libcxx22 on purpose: the
prefixes are fixed by the pkgs, and a relative rpath is exactly what breaks a copied binary.

Recaulk's runtime embeds libnode through its C++ API (node:: and V8), and an installed Recaulk meets node24
releases newer than the one it was built against. So the 10.9 guest also runs the host-loop embedder built
against the headers and libnode of `tests/embed/floor-release`, the oldest release Recaulk's converted apps
accept, on the new libnode. It also checks that every node:: and v8:: name the floor's libnode exports is still
exported (`tests/vm/embed-floor.sh`). A failure doesn't make the release wrong, but it holds the release: the
guest job fails, so nothing publishes. Tell Recaulk, then either raise the floor once Recaulk ships, or add the
release's version to `tests/embed/floor-break-accepted` to publish it anyway. Only Recaulk moves the floor.
Renovate never does.

## libcxx22

`libnode` and every target image link libcxx22's `libc++.1.dylib`, from `/usr/local/mavergreen/libcxx22`,
the path its pkg installs it at, so a program embedding Node shares one libc++ with it: the embedding API
passes `std::` objects across the boundary. The build installs the libcxx22 of the clang-22 release
`components/clang22/version` names (`build/libcxx22.sh`), on Linux too; the two ship in one release, so
libcxx22 has no pin of its own, and its headers are clang22's. The pkg requires libcxx22 at
`components/libcxx22/floor`, the oldest release whose `libc++.1.dylib` exports what node binds. The floor
is no Renovate pin: it moves only when a build binds a symbol the floor lacks.

## Trust

- trust: mavergreen-trust 1 and 2: tests/vm/trust-table.sh

TLS trusts what this Mac trusts: openssl35's default store reads the trust ca-certs compiles (keychain anchors, user-added roots, Never Trust refused, roots from ca-certs' bundle). `tests/vm/trust-table.sh` runs every row of ca-certs' consumer table through node on the 10.9 guest. node has no API that verifies a chain without a completed handshake, and the table ships no private keys, so a loopback server sends only a ServerHello and the row's chain, and the test reads the verify result node's client recorded (`tlsSocket._handle.verifyError`, an internal). Revisit when node gains a public verify-chain API, or that internal goes away: the test then fails rather than skips.

DANE-EE and pinned keys, which the consumer table's README asks a consumer to test, do not apply: Node core has neither, and pinning is app code in `checkServerIdentity`. Revisit when Node core gains DANE or a pinning API.

## Conformance deviations

- self-upstream-exclude:build/prepare-vm-tests.sh: it builds only the guest's test bundle; nothing it makes is in the pkg (release.yml runs it after the Package step).
- self-upstream-exclude:build/build-embed-test.sh: it builds only the host-loop embedder for the guest's test bundle, called only by build/prepare-vm-tests.sh; nothing it makes is in the pkg.
- self-upstream-exclude:build/prepare-sandbox-fixture.sh: it signs only the guest's sandbox test fixture, called only by build/prepare-vm-tests.sh; nothing it makes is in the pkg.
- unlinked:components/libcxx22/floor: the floor fetches nothing, so no release describes its change. It names the oldest libcxx22 release whose `libc++.1.dylib` exports what node binds (see "libcxx22"). libcxx22 ships in clang-22's releases, whose notes the clang22 pin links.
- pin:components/clang22/linux-sha256: verified Linux archive checksum metadata for the clang22 ingredient, written by pins-bot alongside components/clang22/version; the version pin remains the repackage trigger.
- apple-clang:build/build.sh: a cross build on an Apple Silicon Mac compiles gyp's host toolset (torque, mksnapshot and the other build-time generators, never anything that ships) with Apple's clang and the Mac's own SDK, found through xcrun. clang22 cannot yet: it ships a C++ runtime for x86_64 10.9 only, and V8's host tools need a C++20 runtime for arm64. The release build runs on Linux and uses no Apple tool. Exit: clang22 (or the family's own distribution) shipping an arm64 host C++ runtime.
- on-target:compiled-trust-env: `patches/0013-compiled-trust-env-test.patch` skips upstream's test-tls-sni-context-crl-only-openssl-ca where ca-certs' compiled trust is present: the test trusts a CA through SSL_CERT_DIR, which family products do not read (ca-certs CONSUMER.md, "No environment overrides"); without compiled trust it runs as upstream. Revisit if that rule changes.
- on-target:upstream-specialized: upstream internet, documentation-tool, tick-processor and V8-maintenance suites are outside the runtime gate, as are documentation-generated addon examples. Revisit when adding coverage for those facilities; failures in the selected runtime suites are never suppressed.
- on-target:embed-nsapplication: the host-loop embedder's NSApplication case (`--nsapp`) needs a WindowServer session, and the headless 10.9 guest has none (CGSessionCopyCurrentDictionary returns NULL), so the guest skips it and the findings mark it UNVERIFIED. The same loop driven by a bare CFRunLoop runs every case there, and the NSApplication case passed on a 10.9.5 desktop. Exit: a guest with a WindowServer session.
- on-target:updater-ui: package installation and updater registration are covered, but interactive Sparkle UI is not exercised in the headless VM. Revisit with an automated GUI acceptance harness.

`patches/0007-runtime-test-assumptions.patch` adapts three upstream test assumptions
without excluding tests: code cache can come from the installed startup snapshot;
localhost can resolve to any address actually configured on a loopback interface;
and HFS+ timestamps are rounded to whole seconds. The timestamp test probes the
filesystem and retains subsecond checks where supported. Cache-use bookkeeping,
loopback membership, DNS callback arguments, and all stat APIs remain checked.

`patches/0008-buffer-lifetime-positional-writes.patch` keeps the upstream buffer
lifetime stress concurrent while giving each write a disjoint explicit position.
Node documents overlapping asynchronous `fs.write()` calls as unsafe; the original
test also tolerated overlaps. Mavericks' kernel can leave gaps with shared implicit
offsets. Explicit positions isolate the intended buffer-lifetime assertion and
allow checking every write result and the exact total byte count. No runtime write
semantics are changed.

The test bundle carries a sandbox app signed on the build host with upstream's
entitlements. Stock Mavericks can verify and run signed code but its signing
allocator requires developer tools. The sandbox test checks that the fixture's
recorded source digest matches the installed Node, verifies its signature, proves
it launches, then checks the original home-directory denial. This fixture is test
infrastructure; the product package is unchanged by its preparation.

`patches/0011-libuv-sandbox-async-descriptor.patch` fixes sandboxed event-loop
startup: libuv's unused EVFILT_USER descriptor falls back from `/` to `/dev/null`
when opening the root directory is denied. The original root-directory choice
remains first for chroots without `/dev/null`. No sandbox entitlement is added.

The clang ingredient supplies Recaulk’s QoS and Security declarations as well as
its implementations; the Mavergreen build does not use the local MacPorts fallback.
`patches/0009-recaulk-udp-wait.patch` passes libuv’s live UDP reader registrations
to Recaulk’s shared readiness helper. Libuv keeps ownership and dispatch; the
Mavericks empty-datagram compatibility behavior remains in Recaulk.
