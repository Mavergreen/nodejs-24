#!/bin/sh
# platform: host-agnostic
#   usage: sh build/package.sh identity   print the pkg identity as key=value (no build, no version)
#          sh build/package.sh pkg        package the built tree; prints the .pkg path last
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
MAVERICKS_ROOT="$(cd "$SELF/.." && pwd)"; export MAVERICKS_ROOT
. "$SELF/paths.sh"
GROUP="node"
IDENTIFIER="dev.mavergreen.nodejs.${PRODUCT}"
TITLE="Node.js ${NODE_LINE} for Mavericks"
OUT="$NODE_WORK/dist"

identity() {
  printf 'product=%s\ngroup=%s\nline=%s\nprefix=%s\nidentifier=%s\ntitle=%s\n' \
    "$PRODUCT" "$GROUP" "$NODE_LINE" "$PREFIX" "$IDENTIFIER" "$TITLE"
}

pkg() {
  . "$SELF/msc.sh"
  FULL="$(sh "$SELF/full-version.sh" "${RELEASE_MODE:-auto}")"
  [ -x "$SRC/out/Release/node" ] || { echo "package.sh: nothing built at $SRC -- run build/build.sh all first" >&2; exit 1; }
  updater="${UPD_APP:-$NODE_WORK/updater/$PRODUCT-updater.app}"
  [ -d "$updater" ] || { echo "package.sh: no updater at $updater -- run build/updater.sh first" >&2; exit 1; }
  [ -x "$updater/Contents/MacOS/$PRODUCT-updater" ] \
    || { echo "package.sh: $updater has no executable Contents/MacOS/$PRODUCT-updater -- not a built updater" >&2; exit 1; }
  for f in "$NODE_WORK/build-tools.txt" "$(dirname "$updater")/build-tools.txt"; do
    [ -s "$f" ] || { echo "package.sh: no $f -- the build tools that built what ships must be recorded" >&2; exit 1; }
  done
  upd_ver="$(sh "$SELF/plist-string.sh" CFBundleShortVersionString "$updater/Contents/Info.plist")"
  [ "$upd_ver" = "$FULL" ] \
    || { echo "package.sh: $updater is version $upd_ver, not $FULL -- rerun build/updater.sh" >&2; exit 1; }
  PY="$(sed -n 's/^PYTHON=//p' "$SRC/config.mk")"
  [ -n "$PY" ] || { echo "package.sh: $SRC/config.mk names no PYTHON -- was this tree configured?" >&2; exit 1; }
  built_as=native
  grep -q -- '--cross-compiling' "$SRC/config.status" && built_as=cross

  # platform: without it, cp on a Mac carries AppleDouble ._ files and extended attributes into the payload
  COPYFILE_DISABLE=1; export COPYFILE_DISABLE
  stage="$NODE_WORK/stage"; scripts="$NODE_WORK/pkg-scripts"; res="$NODE_WORK/resources"
  rm -rf "$stage" "$scripts" "$res" "$OUT"; mkdir -p "$stage" "$scripts" "$res" "$OUT"
  # platform: Node's `make install` depends on `all`, which re-enters the build without the toolchain
  #           environment build/build.sh sets up; install.py is what that target runs afterwards.
  ( cd "$SRC" && "$PY" tools/install.py install --dest-dir "$stage" --prefix "$PREFIX" ) >&2
  [ -x "$stage$PREFIX/bin/node" ] || { echo "package.sh: staging produced no $PREFIX/bin/node" >&2; exit 1; }
  # spec: INGREDIENTS.md "libnode" -- share/node/embedding.json tells an embedder what this tree ships
  mkdir -p "$stage$PREFIX/share/node"
  sh "$SELF/embedding-json.sh" "$stage$PREFIX" "$FULL" > "$stage$PREFIX/share/node/embedding.json"

  mkdir -p "$stage$PREFIX/libexec/mavergreen"
  cp "$SELF/startup-snapshot.sh" "$stage$PREFIX/libexec/mavergreen/build-startup-snapshot"
  chmod 755 "$stage$PREFIX/libexec/mavergreen/build-startup-snapshot"
  for w in npm:npm/bin/npm-cli.js npx:npm/bin/npx-cli.js corepack:corepack/dist/corepack.js; do
    [ -e "$stage$PREFIX/lib/node_modules/${w#*:}" ] \
      || { echo "package.sh: staged tree has no lib/node_modules/${w#*:} for bin/${w%%:*}" >&2; exit 1; }
    rm -f "$stage$PREFIX/bin/${w%%:*}"
    sh "$SELF/npm-wrapper.sh" "$PREFIX" "$PRODUCT" "${w#*:}" > "$stage$PREFIX/bin/${w%%:*}"
    chmod 755 "$stage$PREFIX/bin/${w%%:*}"
  done
  # spec: build/npm-wrapper.sh -- npm updates with the pkg, and the wrapper refuses npm -g install npm,
  #       so npm must not advise it.
  printf 'update-notifier=false\n' >> "$stage$PREFIX/lib/node_modules/npm/npmrc"
  # spec: build/hooks.sh -- npm globals survive an upgrade: the tree lists what it shipped, and only that stays
  ( cd "$stage$PREFIX" && find lib/node_modules bin -mindepth 1 -maxdepth 1 | LC_ALL=C sort ) > "$NODE_WORK/shipped.txt" \
    || { echo "package.sh: could not list what the tree ships" >&2; exit 1; }
  mv "$NODE_WORK/shipped.txt" "$stage$PREFIX/libexec/mavergreen/shipped.txt"
  prehook="$NODE_WORK/preinstall-hook.sh"; hook="$NODE_WORK/postinstall-hook.sh"
  sh "$SELF/hooks.sh" preinstall "$PREFIX" "$PRODUCT" > "$prehook"
  sh "$SELF/hooks.sh" postinstall "$PREFIX" "$PRODUCT" > "$hook"

  sh "$SHIPYARD/stage_product.sh" --stage "$stage" --product "$PRODUCT" --name "$TITLE" --version "$FULL" \
    --group "$GROUP" --line "$NODE_LINE" --requires "openssl35>=$(tr -d ' \t\r\n' < "$MAVERICKS_ROOT/components/openssl35/version")" --requires "libcxx22>=$(tr -d ' \t\r\n' < "$MAVERICKS_ROOT/components/libcxx22/floor")" --requires ca-certs --scripts-out "$scripts" --preinstall-hook "$prehook" --postinstall-hook "$hook" \
    --updater-app "$updater" >&2
  comp="$(sh "$SHIPYARD/build_component_pkg.sh" --root "$stage" --identifier "$IDENTIFIER" \
            --version "$FULL" --install-location / --scripts "$scripts" --out "$NODE_WORK/component.pkg")"
  cp "$SRC/LICENSE" "$res/LICENSE.txt"
  pkg="$OUT/nodejs-$FULL.pkg"
  sh "$SHIPYARD/set_install_floor.sh" --identifier "$IDENTIFIER" --title "$TITLE" \
    --component "$comp" --out "$pkg" --resources "$res" --license LICENSE.txt --host-arch x86_64 --require-scripts >&2
  rm -f "$comp"
  [ -f "$pkg" ] || { echo "package.sh: set_install_floor.sh produced no $pkg" >&2; exit 1; }

  set -- variant="$built_as" arch=x86_64 prefix="$PREFIX" identifier="$IDENTIFIER" pkg="${pkg##*/}" \
    node_version="$NODE_VERSION" node_line="$NODE_LINE" clang22="$(tr -d ' \t\n' < "$MAVERICKS_ROOT/components/clang22/version")"
  for f in "$NODE_WORK/build-tools.txt" "$(dirname "$updater")/build-tools.txt"; do
    while IFS= read -r l; do set -- "$@" "$l"; done < "$f"
  done
  sh "$SHIPYARD/build-info.sh" "$OUT/build-info-$built_as.txt" "$@" >&2
  echo "$pkg"
}

case "${1:?usage: package.sh <identity|pkg>}" in
  identity) identity ;;
  pkg)      pkg ;;
  *) echo "package.sh: unknown subcommand '$1'" >&2; exit 2 ;;
esac
