#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BLENDER_APP="${BLENDER_APP:-/Applications/Blender.app}"
ARCH="${ARCH:-arm64}"
MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.2}"
SKETCHUP_FRAMEWORK="${SKETCHUP_FRAMEWORK:-$ROOT_DIR/SketchUpAPI.framework}"

if [[ ! -d "$BLENDER_APP" ]]; then
  echo "Blender app not found: $BLENDER_APP" >&2
  echo "Set BLENDER_APP=/path/to/Blender.app and retry." >&2
  exit 1
fi

if [[ ! -d "$SKETCHUP_FRAMEWORK" ]]; then
  echo "SketchUpAPI.framework not found: $SKETCHUP_FRAMEWORK" >&2
  echo "Copy or symlink SketchUpAPI.framework into the repository root, or set SKETCHUP_FRAMEWORK." >&2
  exit 1
fi

PYTHON_BIN="$(find "$BLENDER_APP/Contents/Resources" -path '*/python/bin/python3.*' -type f | sort | tail -n 1)"
if [[ -z "$PYTHON_BIN" ]]; then
  echo "Could not find Blender's bundled Python in $BLENDER_APP." >&2
  exit 1
fi

if ! "$PYTHON_BIN" -c 'import Cython' >/dev/null 2>&1; then
  echo "Cython is not available in Blender's Python: $PYTHON_BIN" >&2
  echo "Install Cython for that interpreter before building." >&2
  exit 1
fi

SDKROOT="${SDKROOT:-$(xcrun --show-sdk-path)}"
PY_VERSION="$("$PYTHON_BIN" -c 'import platform; print(platform.python_version())')"
EXT_SUFFIX="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_config_var("EXT_SUFFIX"))')"
PYCONFIG_INCLUDE="$("$PYTHON_BIN" -c 'import sysconfig; print(sysconfig.get_path("include"))')"

HEADER_ROOT="${CPYTHON_SOURCE_DIR:-$ROOT_DIR/build/python-headers/Python-$PY_VERSION}"
if [[ ! -f "$HEADER_ROOT/Include/Python.h" ]]; then
  mkdir -p "$ROOT_DIR/build/python-headers"
  curl -L "https://www.python.org/ftp/python/$PY_VERSION/Python-$PY_VERSION.tgz" \
    -o "$ROOT_DIR/build/python-headers/Python-$PY_VERSION.tgz"
  tar -xzf "$ROOT_DIR/build/python-headers/Python-$PY_VERSION.tgz" \
    -C "$ROOT_DIR/build/python-headers"
fi

if [[ ! -f "$HEADER_ROOT/Include/Python.h" ]]; then
  echo "Python.h was not found after downloading CPython $PY_VERSION headers." >&2
  exit 1
fi

mkdir -p "$ROOT_DIR/build/temp.macosx-$MACOSX_DEPLOYMENT_TARGET-$ARCH"
mkdir -p "$ROOT_DIR/build/include"

if [[ "$SKETCHUP_FRAMEWORK" != "$ROOT_DIR/SketchUpAPI.framework" ]]; then
  ln -sfn "$SKETCHUP_FRAMEWORK" "$ROOT_DIR/SketchUpAPI.framework"
fi
ln -sfn "$ROOT_DIR/SketchUpAPI.framework/Headers" "$ROOT_DIR/build/include/SketchUpAPI"

"$PYTHON_BIN" -c 'from Cython.Build import cythonize; cythonize(["sketchup.pyx"], compiler_directives={"language_level": "3"})'

OBJECT_FILE="$ROOT_DIR/build/temp.macosx-$MACOSX_DEPLOYMENT_TARGET-$ARCH/sketchup.o"
OUTPUT_FILE="$ROOT_DIR/sketchup$EXT_SUFFIX"

g++ \
  -I"$HEADER_ROOT/Include" \
  -I"$PYCONFIG_INCLUDE" \
  -I"$ROOT_DIR/build/include" \
  -isysroot "$SDKROOT" \
  -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" \
  -arch "$ARCH" \
  -fno-strict-overflow \
  -Wsign-compare \
  -DNDEBUG \
  -g \
  -O3 \
  -Wall \
  -c "$ROOT_DIR/sketchup.cpp" \
  -o "$OBJECT_FILE"

g++ \
  -bundle \
  -undefined dynamic_lookup \
  -isysroot "$SDKROOT" \
  -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" \
  -arch "$ARCH" \
  -headerpad_max_install_names \
  "$OBJECT_FILE" \
  -F "$ROOT_DIR" \
  -framework SketchUpAPI \
  -o "$OUTPUT_FILE"

install_name_tool \
  -change @rpath/SketchUpAPI.framework/Versions/A/SketchUpAPI \
  @loader_path/SketchUpAPI.framework/Versions/A/SketchUpAPI \
  "$OUTPUT_FILE" || true
install_name_tool \
  -change @rpath/SketchUpAPI.framework/Versions/Current/SketchUpAPI \
  @loader_path/SketchUpAPI.framework/Versions/Current/SketchUpAPI \
  "$OUTPUT_FILE" || true

"$PYTHON_BIN" -c "import sys; sys.path.insert(0, '$ROOT_DIR'); import sketchup; print('Loaded', sketchup.__file__)"

echo "Built $OUTPUT_FILE"
