#!/bin/sh
# Electrum-BTCQ: install and run from the source tarball on macOS (or Linux).
#
#   sh contrib/install_from_source.sh
#
# It needs a C compiler (on macOS: the Xcode Command Line Tools, it offers to install them)
# and Python 3.11 or newer (on macOS: from https://www.python.org/downloads/macos/).
# Everything goes into this folder: ./venv, the two native libraries, and a launcher
# "Electrum-BTCQ.command" (double-click it on macOS) plus "Electrum-BTCQ Testnet.command".
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
OS=$(uname -s)

say() { printf '\n==> %s\n' "$*"; }

# 1. C compiler
if [ "$OS" = Darwin ]; then
    if ! xcrun --find cc >/dev/null 2>&1; then
        say "The Xcode Command Line Tools are needed. A window will ask to install them."
        xcode-select --install || true
        echo "When the installation has finished, run this script again."
        exit 1
    fi
    CC=${CC:-cc}
    LIBTARGET=macos
    SECPLIB=libsecp256k1.7.dylib
    SHARED="-dynamiclib -install_name @loader_path/$SECPLIB"
else
    CC=${CC:-cc}
    LIBTARGET=linux
    SECPLIB=libsecp256k1.so.7
    SHARED="-shared -fPIC"
fi
command -v "$CC" >/dev/null 2>&1 || { echo "No C compiler ($CC) found."; exit 1; }

# 2. Python 3.11 or newer
PY=""
for p in python3.14 python3.13 python3.12 python3.11 \
         /Library/Frameworks/Python.framework/Versions/3.14/bin/python3 \
         /Library/Frameworks/Python.framework/Versions/3.13/bin/python3 \
         /Library/Frameworks/Python.framework/Versions/3.12/bin/python3 \
         /Library/Frameworks/Python.framework/Versions/3.11/bin/python3 \
         /opt/homebrew/bin/python3 /usr/local/bin/python3 python3; do
    if command -v "$p" >/dev/null 2>&1 && "$p" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
        PY=$(command -v "$p")
        break
    fi
done
if [ -z "$PY" ]; then
    say "Python 3.11 or newer is needed (the python3 that comes with macOS is too old)."
    echo "Install it from https://www.python.org/downloads/macos/ and run this script again."
    [ "$OS" = Darwin ] && open https://www.python.org/downloads/macos/ || true
    exit 1
fi
say "Using $PY ($("$PY" -c 'import sys; print(sys.version.split()[0])'))"

# 3. ML-DSA-65 library (post-quantum signatures)
say "Building libbtcq_mldsa65"
sh contrib/make_libmldsa65.sh "$LIBTARGET"

# 4. Python environment and Electrum-BTCQ
say "Installing Electrum-BTCQ and its Python packages into ./venv (a few minutes)"
"$PY" -m venv venv
venv/bin/python -m pip install -q --upgrade pip
ELECTRUM_ECC_DONT_COMPILE=1 venv/bin/python -m pip install -q ".[gui,crypto]"

# 5. libsecp256k1, compiled directly (no autotools needed)
say "Building libsecp256k1"
ECCDIR=$(venv/bin/python -c "import importlib.util, os; print(os.path.dirname(importlib.util.find_spec('electrum_ecc').origin))")
ECCVER=$(venv/bin/python -c "import importlib.metadata as m; print(m.version('electrum-ecc'))")
rm -rf build-secp && mkdir build-secp
venv/bin/python -m pip download -q --no-binary :all: --no-deps "electrum-ecc==$ECCVER" -d build-secp
(cd build-secp && tar xzf electrum_ecc-*.tar.gz)
SECPSRC=$(echo build-secp/electrum_ecc-*/libsecp256k1)
"$CC" -O2 -fvisibility=hidden $SHARED \
    -DENABLE_MODULE_RECOVERY=1 -DENABLE_MODULE_EXTRAKEYS=1 -DENABLE_MODULE_SCHNORRSIG=1 -DENABLE_MODULE_ECDH=1 \
    -I"$SECPSRC/include" -I"$SECPSRC/src" \
    "$SECPSRC/src/secp256k1.c" "$SECPSRC/src/precomputed_ecmult.c" "$SECPSRC/src/precomputed_ecmult_gen.c" \
    -o "$ECCDIR/$SECPLIB"
rm -rf build-secp

# 6. Check, and launchers
venv/bin/python -c "import electrum_ecc.ecc_fast as f; assert f._libsecp256k1 is not None, 'libsecp256k1 did not load'"
venv/bin/python -c "from electrum import mldsa; pk, sk = mldsa.keygen(bytes(32)); assert len(pk) == 1952"
for net in "" " Testnet"; do
    f="Electrum-BTCQ$net.command"
    arg=""; [ -n "$net" ] && arg=" --testnet"
    printf '#!/bin/sh\ncd "$(dirname "$0")"\nexec venv/bin/electrum%s "$@"\n' "$arg" > "$f"
    chmod +x "$f"
done

say "Done."
echo "Start Electrum-BTCQ by double-clicking \"Electrum-BTCQ.command\" in this folder,"
echo "or in Terminal: $ROOT/venv/bin/electrum   (add --testnet for the BTCQ testnet)"
