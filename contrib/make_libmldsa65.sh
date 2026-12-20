#!/bin/sh
# Build libbtcq_mldsa65 (ML-DSA-65, PQClean, as vendored in BTCQ Core) next to the electrum package.
# Usage: contrib/make_libmldsa65.sh [linux|win64|macos] [output dir]
set -e
here=$(dirname "$0")
src="$here/../electrum/mldsa65_c"
target=${1:-linux}
out=${2:-$here/../electrum}
files="$src/btcq_mldsa65_lib.c $src/fips202.c $src/ntt.c $src/packing.c $src/poly.c $src/polyvec.c $src/reduce.c $src/rounding.c $src/sign.c $src/symmetric-shake.c"
case "$target" in
  linux) ${CC:-cc} -O2 -fPIC -shared -fvisibility=hidden -I"$src" -o "$out/libbtcq_mldsa65.so" $files ;;
  win64) ${CC:-x86_64-w64-mingw32-gcc} -O2 -shared -I"$src" -o "$out/libbtcq_mldsa65.dll" $files -Wl,--no-insert-timestamp ;;
  macos) ${CC:-cc} -O2 -fPIC -dynamiclib -fvisibility=hidden -I"$src" -o "$out/libbtcq_mldsa65.dylib" $files ;;
  *) echo "unknown target $target" >&2; exit 1 ;;
esac
echo "built $target library in $out"
