// platform: macOS-only -- a 10.9 host that owns its main thread's CFRunLoop and drives libnode's libuv loop from it.
// spec: INGREDIENTS.md "libnode" -- the embedding proof for Recaulk: Node's embedding API with the host, not
//       SpinEventLoop, running the loop. Usage:
//         host-loop [--flags=NAME,...] [--snapshot=yes|no|PATH] [--host-child] CASE.js
//       --snapshot=yes loads the installed startup blob; PATH names another (a missing one tests the fallback).
//       Exit status is the JS exit code, delivered through the process-exit handler. stdout carries the
//       EVENT lines the test asserts on; stderr's last line is "TIMING init=<ms> run=<ms>".
//       Built with HOST_LOOP_CORE, it is a dylib whose C-linkage host_loop_main the --dlopen launcher calls.
#include <CoreFoundation/CoreFoundation.h>
#include <spawn.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "node.h"
#include "uv.h"

#ifndef HOST_LOOP_PREFIX
#error HOST_LOOP_PREFIX must name the installed node prefix
#endif

extern char** environ;

namespace {

using node::CommonEnvironmentSetup;
using node::Environment;
using node::MultiIsolatePlatform;

double NowMs() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return tv.tv_sec * 1000.0 + tv.tv_usec / 1000.0;
}

void Event(const char* name) {
  printf("EVENT %s\n", name);
  fflush(stdout);
}

struct Host {
  uv_loop_t* loop = nullptr;
  MultiIsolatePlatform* platform = nullptr;
  v8::Isolate* isolate = nullptr;
  Environment* env = nullptr;
  bool stopped = false;
  int exit_code = 0;
  CFFileDescriptorRef fd = nullptr;
  CFRunLoopTimerRef timer = nullptr;
  pid_t child = 0;
};

// One turn: run what libuv has ready without blocking; when the loop has nothing left, do what
// SpinEventLoop does (drain platform tasks, beforeExit, exit) but from the host's run loop; then
// re-arm the run loop's wakeups on libuv's backend fd and timeout.
void Pump(Host* h) {
  if (h->stopped) return;
  uv_run(h->loop, UV_RUN_NOWAIT);
  if (!h->stopped && !uv_loop_alive(h->loop)) {
    h->platform->DrainTasks(h->isolate);
    if (!h->stopped && !uv_loop_alive(h->loop)) {
      if (node::EmitProcessBeforeExit(h->env).IsNothing()) {
        h->stopped = true;
      } else if (!h->stopped && !uv_loop_alive(h->loop)) {
        h->exit_code = node::EmitProcessExit(h->env).FromMaybe(1);
        h->stopped = true;
      }
    }
  }
  if (h->stopped) {
    CFRunLoopStop(CFRunLoopGetMain());
    return;
  }
  CFFileDescriptorEnableCallBacks(h->fd, kCFFileDescriptorReadCallBack);
  int timeout = uv_backend_timeout(h->loop);
  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  CFRunLoopTimerSetNextFireDate(
      h->timer, timeout < 0 ? now + 365.0 * 24 * 3600 : now + timeout / 1000.0);
}

void OnFd(CFFileDescriptorRef, CFOptionFlags, void* info) { Pump(static_cast<Host*>(info)); }
void OnTimer(CFRunLoopTimerRef, void* info) { Pump(static_cast<Host*>(info)); }

void OnChildPoll(CFRunLoopTimerRef timer, void* info) {
  Host* h = static_cast<Host*>(info);
  int status;
  if (h->child != 0 && waitpid(h->child, &status, WNOHANG) == h->child) {
    h->child = 0;
    Event("host-child-reaped");
    CFRunLoopTimerInvalidate(timer);
  }
}

struct FlagName {
  const char* name;
  node::ProcessInitializationFlags::Flags flag;
};
#define F(n) {#n, node::ProcessInitializationFlags::n}
const FlagName kFlags[] = {
    F(kEnableStdioInheritance), F(kDisableNodeOptionsEnv), F(kDisableCLIOptions),
    F(kNoICU), F(kNoStdioInitialization), F(kNoDefaultSignalHandling),
    F(kNoInitOpenSSL), F(kNoParseGlobalDebugVariables), F(kNoAdjustResourceLimits),
    F(kNoUseLargePages), F(kNoPrintHelpOrVersionOutput),
};
#undef F

bool ParseFlags(const std::string& list, uint64_t* out) {
  size_t start = 0;
  while (start <= list.size()) {
    size_t comma = list.find(',', start);
    std::string name = list.substr(start, comma == std::string::npos ? std::string::npos : comma - start);
    if (!name.empty()) {
      bool found = false;
      for (const FlagName& f : kFlags) {
        if (name == f.name) {
          *out |= f.flag;
          found = true;
        }
      }
      if (!found) {
        fprintf(stderr, "host-loop: unknown or unsupported flag %s\n", name.c_str());
        return false;
      }
    }
    if (comma == std::string::npos) break;
    start = comma + 1;
  }
  return true;
}

}  // namespace

extern "C" __attribute__((visibility("default"))) int host_loop_main(int argc, char** argv) {
  double t0 = NowMs();
  uint64_t flags = node::ProcessInitializationFlags::kNoFlags;
  bool host_child = false;
  // spec: share/node/embedding.json "startup_snapshot" -- the installed blob, unless a test names another
  std::string snapshot;
  std::string script;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a.rfind("--flags=", 0) == 0) {
      if (!ParseFlags(a.substr(8), &flags)) return 2;
    } else if (a == "--snapshot=yes") {
      snapshot = HOST_LOOP_PREFIX "/lib/node/startup.blob";
    } else if (a == "--snapshot=no") {
      snapshot.clear();
    } else if (a.rfind("--snapshot=", 0) == 0) {
      snapshot = a.substr(11);
    } else if (a == "--host-child") {
      host_child = true;
    } else if (script.empty() && a.rfind("--", 0) != 0) {
      script = a;
    } else {
      fprintf(stderr, "usage: host-loop [--flags=NAME,...] [--snapshot=yes|no|PATH] [--host-child] CASE.js\n");
      return 2;
    }
  }
  if (script.empty()) {
    fprintf(stderr, "usage: host-loop [--flags=NAME,...] [--snapshot=yes|no|PATH] [--host-child] CASE.js\n");
    return 2;
  }

  std::vector<std::string> args = {argv[0], script};
  std::shared_ptr<node::InitializationResult> init = node::InitializeOncePerProcess(
      args, static_cast<node::ProcessInitializationFlags::Flags>(flags));
  for (const std::string& e : init->errors()) fprintf(stderr, "host-loop: %s\n", e.c_str());
  if (init->early_return()) return init->exit_code();
  MultiIsolatePlatform* platform = init->platform();

  // Any problem with the blob falls back to starting without one. EmbedderSnapshotData::FromBlob aborts
  // (CHECK_EQ) on a blob without Node's snapshot magic, so the host checks the magic itself first.
  // spec: Node src/env.h -- SnapshotData::kMagic
  constexpr uint32_t kSnapshotMagic = 0x143da19;
  node::EmbedderSnapshotData::Pointer snap;
  if (!snapshot.empty()) {
    FILE* fp = fopen(snapshot.c_str(), "rb");
    std::vector<char> blob;
    if (fp != nullptr) {
      char buf[65536];
      size_t n;
      while ((n = fread(buf, 1, sizeof(buf), fp)) > 0) blob.insert(blob.end(), buf, buf + n);
      fclose(fp);
    }
    uint32_t magic = 0;
    if (blob.size() >= sizeof(magic)) memcpy(&magic, blob.data(), sizeof(magic));
    if (magic == kSnapshotMagic) snap = node::EmbedderSnapshotData::FromBlob(blob);
    Event(snap ? "snapshot-loaded" : "snapshot-fallback");
  }

  std::vector<std::string> errors;
  std::unique_ptr<CommonEnvironmentSetup> setup =
      snap ? CommonEnvironmentSetup::CreateFromSnapshot(platform, &errors, snap.get(), init->args(),
                                                        init->exec_args())
           : CommonEnvironmentSetup::Create(platform, &errors, init->args(), init->exec_args());
  if (!setup) {
    for (const std::string& e : errors) fprintf(stderr, "host-loop: %s\n", e.c_str());
    return 1;
  }

  Host h;
  h.loop = setup->event_loop();
  h.platform = platform;
  h.isolate = setup->isolate();
  h.env = setup->env();
  double t1 = 0, t2 = 0;
  {
    v8::Locker locker(h.isolate);
    v8::Isolate::Scope isolate_scope(h.isolate);
    v8::HandleScope handle_scope(h.isolate);
    v8::Context::Scope context_scope(setup->context());
    node::SetProcessExitHandler(h.env, [&h](Environment* env, int code) {
      h.exit_code = code;
      h.stopped = true;
      node::Stop(env);
    });

    CFFileDescriptorContext fctx = {0, &h, nullptr, nullptr, nullptr};
    h.fd = CFFileDescriptorCreate(nullptr, uv_backend_fd(h.loop), false, OnFd, &fctx);
    CFRunLoopSourceRef src = CFFileDescriptorCreateRunLoopSource(nullptr, h.fd, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    CFRunLoopTimerContext tctx = {0, &h, nullptr, nullptr, nullptr};
    h.timer = CFRunLoopTimerCreate(nullptr, CFAbsoluteTimeGetCurrent() + 365.0 * 24 * 3600,
                                   365.0 * 24 * 3600, 0, 0, OnTimer, &tctx);
    CFRunLoopAddTimer(CFRunLoopGetMain(), h.timer, kCFRunLoopCommonModes);

    if (host_child) {
      // spec: the host reaps its own child while libuv reaps Node's, concurrently.
      char* const child_argv[] = {const_cast<char*>("/usr/bin/true"), nullptr};
      if (posix_spawn(&h.child, "/usr/bin/true", nullptr, nullptr, child_argv, environ) != 0) {
        fprintf(stderr, "host-loop: cannot spawn /usr/bin/true\n");
        return 1;
      }
      CFRunLoopTimerContext cctx = {0, &h, nullptr, nullptr, nullptr};
      CFRunLoopTimerRef poll =
          CFRunLoopTimerCreate(nullptr, CFAbsoluteTimeGetCurrent() + 0.01, 0.01, 0, 0, OnChildPoll, &cctx);
      CFRunLoopAddTimer(CFRunLoopGetMain(), poll, kCFRunLoopCommonModes);
      CFRelease(poll);
    }

    v8::MaybeLocal<v8::Value> ret = node::LoadEnvironment(
        h.env,
        "const publicRequire = require('module').createRequire(process.argv[1]);"
        "globalThis.require = publicRequire;"
        "publicRequire(process.argv[1]);");
    t1 = NowMs();
    if (ret.IsEmpty() && !h.stopped) {
      h.exit_code = 1;
      h.stopped = true;
    }
    Pump(&h);
    if (!h.stopped) CFRunLoopRun();
    t2 = NowMs();
    CFRunLoopRemoveSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    CFRelease(src);
    CFRunLoopTimerInvalidate(h.timer);
    CFRelease(h.timer);
    CFFileDescriptorInvalidate(h.fd);
    CFRelease(h.fd);
  }
  Event("host-after-exit");
  if (h.child != 0) {
    int status;
    if (waitpid(h.child, &status, 0) == h.child) Event("host-child-reaped");
  }
  setup.reset();
  node::TearDownOncePerProcess();
  fprintf(stderr, "TIMING init=%.0f run=%.0f\n", t1 - t0, t2 - t1);
  return h.exit_code;
}

#ifndef HOST_LOOP_CORE
int main(int argc, char** argv) { return host_loop_main(argc, argv); }
#endif
