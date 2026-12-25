# Line 24 patches

Applied by `build/build.sh` with `patch -p1` (Apple patch 2.0-safe; no --merge) after fetch+verify.
- 0001-availability-macros.patch: include <AvailabilityMacros.h> in V8/libuv sources that need it on 10.9.
- 0002-v8-disable-signpost.patch: drop <os/signpost.h> (absent on 10.9) and disable V8 system instrumentation.
- 0003-default-startup-snapshot.patch: with no embedded startup snapshot (we build --without-node-snapshot),
  load `<prefix>/lib/node/startup.blob` -- generated on the target at install time -- and start without it
  on any problem instead of failing.
- 0004-python-314.patch: backport Node's Python 3.14 configure support when the pinned upstream source
  lacks it, by preferring `python3.14` and accepting `(3, 14)`.

Deterministic source edits awkward as context patches (common.gypi deployment target, V8 safepoint
pthread_override removal) live as a `fixups` step in build/build.sh, not here.

- 0005-python-315.patch: extend configure selection and acceptance to Python 3.15.
  The release build and native-fixture generation exercise this interpreter; applying it is a no-op
  once upstream already selects and accepts 3.15.
- 0006-v8-std-hash.patch: backport V8's fix for inconsistent integral hashes with libc++ 22.
- 0007-runtime-test-assumptions.patch: retain upstream behavioral assertions while accounting for
  install-time builtin code cache, configured loopback addresses, and measured whole-second
  filesystem timestamps. These are test adaptations, not exclusions; all three tests still run.
  The sandbox test also reports codesign stderr when signing fails, so VM failures are diagnosable.
- 0008-buffer-lifetime-positional-writes.patch: preserve concurrent buffer-lifetime stress with
  disjoint explicit offsets instead of the documented-unsafe implicit-offset race. Check every
  write's result and the full expected byte count, rather than accepting overlaps and >1000 bytes.
- 0009-recaulk-udp-wait.patch: adapt libuv’s live UDP reader registrations to Recaulk’s
  shared wait API, preserving empty-datagram readiness on Mavericks. Generic compatibility
  behavior lives in Recaulk; libuv retains descriptor ownership and event dispatch.
- 0010-host-prepared-sandbox-fixture.patch: use a host-signed sandbox app when supplied by the
  test bundle, since stock Mavericks lacks codesign_allocate. Match the installed Node's SHA-256,
  verify the signature, require a successful launch, and retain the upstream home-directory denial
  assertion. Without a prepared fixture, the original local-signing path remains available.
- 0011-libuv-sandbox-async-descriptor.patch: lets libuv's EVFILT_USER placeholder
  use `/dev/null` when App Sandbox denies reading `/`. Keeps the upstream
  chroot-without-`/dev/null` behavior from libuv#4689. This changes libuv's choice
  of an unused descriptor, not system API semantics or sandbox permissions.
- 0012-linux-host-toolset.patch: lets a cross build run on a Linux host. With `host_os=linux`
  (`build.sh host-env` sets it through GYP_DEFINES) gyp's host toolset gets libuv's and V8's Linux
  platform sources instead of Darwin's, and gyp stops asking for Xcode or the Command Line Tools on a
  host that has neither, and Node's configure picks V8's wasm SIMD256 revectorizer, the shared-library
  suffix and whether to record xcode_version by the target OS rather than the build host's (process.config
  carries the last two). V8's heap confines its mmap hints to one 32-bit
  region on Darwin, and mksnapshot writes addresses from that region into the startup snapshot, so a Linux
  host confines them too when the target is macOS. The target toolset, and any Mac host, are unchanged.
- 0013-compiled-trust-env-test.patch: skip test-tls-sni-context-crl-only-openssl-ca where ca-certs'
  compiled trust is present, since it trusts a CA through SSL_CERT_DIR, which family products do not
  read (ca-certs CONSUMER.md, "No environment overrides"). Without compiled trust it runs as upstream.
- 0014-shared-absolute-rpaths.patch: drop upstream's `@loader_path` and `@loader_path/../lib` rpaths
  from node, cctest, embedtest and shared_embedtest. build/build.sh gives every target executable the
  absolute rpath of the installed lib instead, so a copy of node (an app bundle, a test's temp dir) loads
  the installed libnode, and nothing beside a binary can load first.
- 0015-shared-lib-util-installed-libnode.patch: on macOS, tests' `getSharedLibPath()` names the installed
  `<prefix>/lib/libnode.<M>.dylib`, the one node loads through its absolute rpath (0014), not upstream's
  libnode beside the executable. test-abort-backtrace still requires a native frame from that libnode.
