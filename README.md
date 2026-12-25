# Node.js 24 for Mavericks

Node.js runtime for Mac OS X 10.9 Mavericks.

## Getting started

```sh
sudo installer -pkg nodejs-<version>.pkg -target /
```

In a new Terminal:

```sh
node-24 hello.js
```

## Embedding libnode

The pkg ships Node as a library too: `/usr/local/mavergreen/node24/lib/libnode.137.dylib` (x86_64, Mac OS X
10.9 and later, install name `@rpath/libnode.137.dylib`; 137 is `NODE_MODULE_VERSION`), its headers in
`include/node`, and `bin/node` itself links it. A program embedding it gets the same engine, ABI and
addon compatibility as `node`.

- **Build against it on Linux** (a cross build with clang22) by fetching the release's tree:
  `fetch_product_pkg.sh --asset nodejs-<tag>.pkg node24 <tag> <dir>` (shipyard) extracts the headers and the
  dylib.
- **Link libcxx22's C++ runtime**, `/usr/local/mavergreen/libcxx22/lib/libc++.1.dylib`, the one libnode
  uses: the embedding API passes `std::` objects across the boundary, so a host must not link a hidden or
  static libc++. Add the absolute rpaths `/usr/local/mavergreen/node24/lib` and
  `/usr/local/mavergreen/libcxx22/lib`.
- **Read `share/node/embedding.json`** for everything else: `node_version`, `module_version`, `napi_version`,
  `dylib`, `install_name`, `headers`, `startup_snapshot`, the `cxx_runtime` (libcxx22 and its minimum
  version), and the `defines` and `cxxflags` to compile with. Paths are relative to the prefix. The
  `startup_snapshot` file can be missing (an install on another volume): then start without a snapshot,
  as `node` does; the document is still valid.
  - Fail closed: refuse a document whose `schema` you don't know, or with a field missing or unknown.
  - A new schema ships as an extra file, `embedding.v<N>.json`, beside every older one still written, so an
    update never strands a deployed reader.
  - Module versions don't mix: a host compiled against module-137 headers may load only a libnode whose
    `module_version` is 137.
- **Driving the event loop from a host's run loop** (CFRunLoop, NSApplication) works on 10.9. The
  findings, including `beforeExit`/`exit`, platform tasks and the startup snapshot, are measured on 10.9
  by every release build: `vm-results/embedding-findings.md` in its `mavericks-test-results` artifact.

What changes for `node` itself:

- Single executable applications (`--experimental-sea-config` plus `postject`) are not supported: the fuse
  they look for now lives in libnode.
- `--use-largepages` does nothing but say that large pages are not supported.
- `process.config` describes the shared build: `node_shared` is `'true'`, `node_target_type` is
  `'shared_library'` and `force_dynamic_crt` is `1`.
