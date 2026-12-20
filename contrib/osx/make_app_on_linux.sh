#!/bin/bash
# Electrum-BTCQ: build the macOS app on Linux (no Mac needed).
#
#   contrib/osx/make_app_on_linux.sh ARCH SDIST SDK OUTDIR
#     ARCH   arm64 (Apple Silicon) or x86_64 (Intel)
#     SDIST  Electrum-BTCQ source tarball (contrib/build-linux/sdist)
#     SDK    extracted macOS SDK (as used by BTCQ Core's depends: Xcode-*-extracted-SDK-with-libcxx-headers)
#     OUTDIR where Electrum-BTCQ-<version>-<arch>-macos-app.zip is written
#
# The app is a relocatable CPython for macOS (python-build-standalone, checksum-verified),
# the official macOS wheels of Electrum's pinned dependencies (PyQt6, cryptography, aiohttp...),
# Electrum-BTCQ itself, and libsecp256k1 + libbtcq_mldsa65 cross-compiled with clang/lld
# against the macOS SDK (arm64 binaries get the linker's ad-hoc signature).
# Needs: clang, ld64.lld, python3 with pip, curl, zip, rsvg/none.
set -euo pipefail

ARCH=$1; SDIST=$(realpath "$2"); SDK=$(realpath "$3"); OUTDIR=$(realpath "$4")
here=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$here/../.." && pwd)
PBS_TAG=20261215
PY_VER=3.12.16
case "$ARCH" in
  arm64)  PBS_ARCH=aarch64; PLAT=macosx_11_0_arm64; TARGET=arm64-apple-macos11 ;;
  x86_64) PBS_ARCH=x86_64;  PLAT=macosx_12_0_x86_64; TARGET=x86_64-apple-macos12 ;;
  *) echo "ARCH must be arm64 or x86_64"; exit 1 ;;
esac
WORK=$(mktemp -d /var/tmp/electrum-btcq-mac-XXXX)
trap 'rm -rf "$WORK"' EXIT
PIP="python3 -m pip"
[ -n "${PIP_BIN:-}" ] && PIP="$PIP_BIN"

echo "== sources"
tar xzf "$SDIST" -C "$WORK"
SRC=$(echo "$WORK"/Electrum-BTCQ-*)
VERSION=$(basename "$SRC" | sed 's/^Electrum-BTCQ-//')
APP="$WORK/Electrum-BTCQ.app"
C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources"

echo "== python $PY_VER ($PBS_ARCH)"
PBS="cpython-$PY_VER+$PBS_TAG-$PBS_ARCH-apple-darwin-install_only.tar.gz"
curl -sSfL -o "$WORK/$PBS" "https://github.com/astral-sh/python-build-standalone/releases/download/$PBS_TAG/${PBS//+/%2B}"
curl -sSfL -o "$WORK/SHA256SUMS" "https://github.com/astral-sh/python-build-standalone/releases/download/$PBS_TAG/SHA256SUMS"
(cd "$WORK" && grep " $PBS\$" SHA256SUMS | sha256sum -c -)
tar xzf "$WORK/$PBS" -C "$C/Resources"   # -> Resources/python
PYH="$C/Resources/python"
SP="$PYH/lib/python3.12/site-packages"
rm -rf "$PYH/include" "$PYH/share" "$PYH/lib/python3.12/test" "$PYH/lib/python3.12/idlelib" \
       "$PYH/lib/python3.12/tkinter" "$PYH/lib/python3.12/turtledemo" "$PYH/lib/"tcl* "$PYH/lib/"tk* \
       "$PYH/lib/"itcl* "$PYH/lib/"thread* "$PYH/lib/libtcl"* "$PYH/lib/python3.12/lib-dynload/_tkinter"*
rm -rf "$SP"/pip* "$SP"/setuptools* "$SP"/_distutils_hack "$SP"/distutils-precedence.pth

echo "== dependencies (macOS wheels for $PLAT)"
WH="$WORK/wheels"; mkdir -p "$WH"
REQS="$WORK/reqs.txt"
(grep -v "^ *--hash\|^#\|^$" "$SRC/contrib/deterministic-build/requirements.txt"
 grep -v "^ *--hash\|^#\|^$" "$SRC/contrib/deterministic-build/requirements-binaries-mac.txt") \
  | sed 's/ \\$//' | grep -v -E "^(pip|setuptools|wheel|electrum-ecc|electrum-aionostr)==" | sort -u > "$REQS"
# pure-python packages published only as source: build their wheels here
ECC=$(grep -h "^electrum-ecc==" "$SRC/contrib/deterministic-build/requirements.txt" | sed 's/ .*//')
NOSTR=$(grep -h "^electrum-aionostr==" "$SRC/contrib/deterministic-build/requirements.txt" | sed 's/ .*//')
ELECTRUM_ECC_DONT_COMPILE=1 $PIP wheel -q --no-deps --no-binary :all: "$ECC" "$NOSTR" -w "$WH"
for w in "$WH"/electrum_ecc-*.whl; do  # pure python when not compiled: retag
    case "$w" in *py3-none-any.whl) ;; *) mv "$w" "$(echo "$w" | sed 's/py3-none-.*\.whl$/py3-none-any.whl/')";; esac
done
(cd "$SRC" && $PIP wheel -q --no-deps . -w "$WH")
$PIP install -q --target "$SP" --platform "$PLAT" --python-version 3.12 --implementation cp --abi cp312 \
    --only-binary=:all: --find-links "$WH" -r "$REQS" "$WH"/electrum_ecc-*.whl "$WH"/electrum_aionostr-*.whl "$WH"/electrum-*.whl
rm -f "$SP"/electrum_ecc/libsecp256k1.*   # never ship a host library

echo "== Qt: keep what the Qt GUI uses"
QT="$SP/PyQt6/Qt6"
keep='QtCore|QtGui|QtWidgets|QtSvg|QtSvgWidgets|QtNetwork|QtPrintSupport|QtDBus|QtOpenGL|QtOpenGLWidgets'
for fw in "$QT"/lib/*.framework; do
    n=$(basename "$fw" .framework); echo "$n" | grep -qE "^($keep)\$" || rm -rf "$fw"
done
rm -f "$QT"/lib/libav*.dylib "$QT"/lib/libsw*.dylib
rm -rf "$QT"/qml "$QT"/plugins/{multimedia,qmltooling,qmllint,sceneparsers,geometryloaders,renderers,renderplugins,sensors,position,canbus,texttospeech,webview,designer,assetimporters,sqldrivers,generic,networkinformation,tls/libqopensslbackend.dylib,scxmldatamodel,help,qmlls,imageformats/libqpdf.dylib}
for m in "$SP"/PyQt6/*.abi3.so; do
    n=$(basename "$m" .abi3.so); echo "$n" | grep -qE "^($keep|sip)\$" || rm -f "$m" "$SP/PyQt6/$n.pyi"
done
rm -rf "$SP"/PyQt6/bindings "$SP"/PyQt6/uic "$SP"/PyQt6/lupdate

echo "== native libraries ($TARGET)"
CFLAGS="--target=$TARGET -isysroot $SDK -fuse-ld=lld -O2 -dynamiclib -fvisibility=hidden"
M="$SRC/electrum/mldsa65_c"
clang $CFLAGS -install_name @loader_path/libbtcq_mldsa65.dylib -I"$M" -o "$SP/electrum/libbtcq_mldsa65.dylib" \
    "$M"/btcq_mldsa65_lib.c "$M"/fips202.c "$M"/ntt.c "$M"/packing.c "$M"/poly.c "$M"/polyvec.c \
    "$M"/reduce.c "$M"/rounding.c "$M"/sign.c "$M"/symmetric-shake.c
mkdir -p "$WORK/secp"
$PIP download -q --no-deps --no-binary :all: "$ECC" -d "$WORK/secp"
(cd "$WORK/secp" && tar xzf electrum_ecc-*.tar.gz)
S=$(echo "$WORK"/secp/electrum_ecc-*/libsecp256k1)
clang $CFLAGS -install_name @loader_path/libsecp256k1.7.dylib \
    -DENABLE_MODULE_RECOVERY=1 -DENABLE_MODULE_EXTRAKEYS=1 -DENABLE_MODULE_SCHNORRSIG=1 -DENABLE_MODULE_ECDH=1 \
    -I"$S/include" -I"$S/src" "$S/src/secp256k1.c" "$S/src/precomputed_ecmult.c" "$S/src/precomputed_ecmult_gen.c" \
    -o "$SP/electrum_ecc/libsecp256k1.7.dylib"

echo "== bundle"
cp "$PYH/bin/python3.12" "$C/MacOS/python3"
cp "$SRC/electrum/gui/icons/electrum.icns" "$C/Resources/electrum.icns"
cat > "$C/MacOS/Electrum-BTCQ" <<'EOF'
#!/bin/sh
# Electrum-BTCQ launcher: run the bundled Python with the bundled packages only.
C="$(cd "$(dirname "$0")/.." && pwd)"
export PYTHONHOME="$C/Resources/python"
export PYTHONNOUSERSITE=1
unset PYTHONPATH
exec "$C/MacOS/python3" -s "$C/Resources/python/lib/python3.12/site-packages/bin/electrum" "$@"
EOF
chmod +x "$C/MacOS/Electrum-BTCQ" "$C/MacOS/python3"
cat > "$C/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Electrum-BTCQ</string>
  <key>CFBundleDisplayName</key><string>Electrum-BTCQ</string>
  <key>CFBundleIdentifier</key><string>com.btcquantumproof.electrum-btcq</string>
  <key>CFBundleExecutable</key><string>Electrum-BTCQ</string>
  <key>CFBundleIconFile</key><string>electrum.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.finance</string>
</dict>
</plist>
EOF
find "$APP" -name "__pycache__" -prune -exec rm -rf {} +

echo "== zip"
mkdir -p "$OUTDIR"
OUT="$OUTDIR/Electrum-BTCQ-$VERSION-$ARCH-macos-app.zip"
rm -f "$OUT"
(cd "$WORK" && TZ=UTC find Electrum-BTCQ.app -exec touch -h -d "2026-12-20 00:00:00" {} + && \
  find Electrum-BTCQ.app | LC_ALL=C sort | zip -q -X -y "$OUT" -@)
du -sh "$APP" "$OUT"
echo "built $OUT"
