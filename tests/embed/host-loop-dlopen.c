// platform: macOS-only -- the --dlopen host: no rpath and no libnode load command of its own.
// spec: INGREDIENTS.md "libnode" -- an embedder may dlopen libnode by its absolute path with RTLD_NOW|RTLD_LOCAL;
//       libnode's own absolute rpaths must then resolve openssl35 and libcxx22. This launcher does that, then
//       loads libhost-loop-core.dylib beside itself and calls its C-linkage host_loop_main.
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#if !defined(HOST_LOOP_PREFIX) || !defined(HOST_LOOP_LIBNODE)
#error HOST_LOOP_PREFIX and HOST_LOOP_LIBNODE must name the installed libnode
#endif

int main(int argc, char** argv) {
  const char* lib = HOST_LOOP_PREFIX "/lib/" HOST_LOOP_LIBNODE;
  if (dlopen(lib, RTLD_NOW | RTLD_LOCAL) == NULL) {
    fprintf(stderr, "host-loop-dlopen: dlopen %s: %s\n", lib, dlerror());
    return 3;
  }
  printf("EVENT dlopen-libnode\n");
  fflush(stdout);
  char exe[PATH_MAX], core[PATH_MAX];
  uint32_t size = sizeof(exe);
  if (_NSGetExecutablePath(exe, &size) != 0 || realpath(exe, core) == NULL) return 3;
  char* slash = strrchr(core, '/');
  if (slash == NULL || (size_t)(slash - core) + sizeof("/libhost-loop-core.dylib") > sizeof(core)) return 3;
  strcpy(slash, "/libhost-loop-core.dylib");
  void* h = dlopen(core, RTLD_NOW | RTLD_LOCAL);
  if (h == NULL) {
    fprintf(stderr, "host-loop-dlopen: dlopen %s: %s\n", core, dlerror());
    return 3;
  }
  int (*entry)(int, char**) = (int (*)(int, char**))dlsym(h, "host_loop_main");
  if (entry == NULL) {
    fprintf(stderr, "host-loop-dlopen: no host_loop_main in %s\n", core);
    return 3;
  }
  return entry(argc, argv);
}
