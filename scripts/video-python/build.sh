#!/bin/bash
# Builds Kite's yt-dlp as one program: CPython, OpenSSL, zstd, brotli, cffi's backend and PyCryptodome's
# C code linked statically (the versions yt-dlp's official macOS program bundles), with the official
# program's own compiled Python modules packed inside (pack.py). The official program is ~70 separately
# signed libraries; macOS checks each one the first time it loads, which made the first run after an
# install or update take 17-29 s.
#
# Usage: scripts/video-python/build.sh <arch> <sources> <work> <official> <output>
#   sources   folder with the unpacked sources (see build-video-tools.sh), path without spaces
#   work      empty folder for this architecture's build
#   official  yt-dlp's official macOS program (yt-dlp_macos.zip), unpacked
# An Intel build on Apple Silicon runs the Python it builds under Rosetta.
set -euo pipefail
arch=$1 sources=$2 work=$3 official=$4 output=$5
here="$(cd "$(dirname "$0")" && pwd)"
jobs=$(sysctl -n hw.ncpu)
python="$sources/Python-3.14.7" openssl="$sources/openssl-3.5.7" zstd="$sources/zstd-1.5.7"
brotli="$sources/brotli-1.2.1" cffi="$sources/cffi-2.1.1" crypto="$sources/pycryptodomex-3.24.2"
export MACOSX_DEPLOYMENT_TARGET=13.0
target=(-arch "$arch" -mmacosx-version-min=13.0)
run() { arch "-$arch" "$@"; }  # configure scripts ask the running system for its architecture
mkdir -p "$work/lib" "$work/include" "$work/openssl" "$work/python" "$work/zstd" "$work/objects"

# OpenSSL. Everything that shows in a TLS handshake stays at its default; left out are parts Python
# can't reach. The folder for its settings is the one in the official program.
(cd "$work/openssl"
 CC=clang CFLAGS="-Os ${target[*]}" "$openssl/Configure" "darwin64-$arch-cc" no-shared no-tests no-apps no-docs no-module no-engine no-dso no-legacy no-sm2-precomp \
   --prefix="$work" --libdir=lib --openssldir=/Library/Frameworks/Python.framework/Versions/3.14/etc/openssl
 make -j"$jobs" build_libs
 make install_dev)
cp -R "$zstd/lib/." "$work/zstd"
make -C "$work/zstd" -j"$jobs" libzstd.a CC=clang CFLAGS="-Os ${target[*]}" ZSTD_LEGACY_SUPPORT=0
cp "$work/zstd/libzstd.a" "$work/lib/"
cp "$work"/zstd/*.h "$work/include/"

# CPython with its C modules built in. Disabled: what the official program lacks too, and modules only
# used by the Python modules pack.py leaves out.
(cd "$work/python"
 run env CC=clang CFLAGS="${target[*]}" LDFLAGS="${target[*]}" OPT="-DNDEBUG -O2" MODULE_BUILDTYPE=static \
   LIBZSTD_CFLAGS="-I$work/include" LIBZSTD_LIBS="-L$work/lib -lzstd" \
   "$python/configure" --disable-shared --with-lto=thin --with-openssl="$work" --disable-test-modules --without-ensurepip
 left_out="_lsprof|_remote_debugging|_interpchannels|_zoneinfo|cmath|_dbm|_gdbm|readline|syslog|_posixshmem|_multiprocessing"
 left_out="$left_out|_curses|_curses_panel|_sqlite3|_lzma|_tkinter"
 # Python 3.14 loads libffi callbacks on import, which can hang the signed Intel helper
 # (CPython #160627). yt-dlp works without this optional module.
 [ "$arch" != x86_64 ] || left_out="$left_out|_ctypes"
 sed -i '' -E "/^($left_out) /d" Modules/Setup.stdlib
 "$python/Modules/makesetup" -c "$python/Modules/config.c.in" -s Modules Modules/Setup.local Modules/Setup.stdlib Modules/Setup.bootstrap "$python/Modules/Setup"
 mv config.c Modules
 run make -j"$jobs" python.exe)

# The other C code, linked in instead of loaded.
objects="$work/objects"
flags=("${target[@]}" -Os -flto=thin -w -I"$work/include" -I"$python/Include" -I"$work/python")
crypto_flags=("${flags[@]}" -std=c99 -I"$crypto/src" -I"$crypto/src/libtom" -DPYCRYPTO_LITTLE_ENDIAN -DSYS_BITS=64 -DLTC_NO_ASM
  -DHAVE_STDINT_H -DHAVE_POSIX_MEMALIGN -DHAVE_UINT128)
crypto_sources="MD2 MD4 MD5 SHA1 SHA224 SHA256 SHA384 SHA512 RIPEMD160 keccak blake2b blake2s ghash_portable AES ARC2 blowfish
  blowfish_eks CAST DES DES3 pkcs1_decode raw_ecb raw_cbc raw_cfb raw_ofb raw_ctr raw_ocb ARC4 Salsa20 chacha20 scrypt strxor modexp mont3 cpuid"
if [ "$arch" = x86_64 ]; then
  crypto_sources="$crypto_sources AESNI ghash_clmul"
  crypto_flags+=(-DHAVE_CPUID_H -DHAVE_WMMINTRIN_H -DHAVE_TMMINTRIN_H -DUSE_SSE2 -DHAVE_X86INTRIN_H -msse2 -maes -mpclmul -mssse3)
fi
for name in $crypto_sources; do clang "${crypto_flags[@]}" -c "$crypto/src/$name.c" -o "$objects/crypto_$name.o"; done
for file in "$brotli"/c/common/*.c "$brotli"/c/dec/*.c; do  # no encoder: see main.c
  clang "${flags[@]}" -I"$brotli/c/include" -c "$file" -o "$objects/brotli_$(basename "$(dirname "$file")")_$(basename "$file" .c).o"
done
clang "${flags[@]}" -I"$brotli/c/include" -DBROTLI_VERSION='"1.2.1"' -c "$brotli/python/_brotli.c" -o "$objects/brotli.o"
clang "${flags[@]}" -DFFI_BUILDING=1 -DHAVE_SYNC_SYNCHRONIZE -DUSE__THREAD -iwithsysroot/usr/include/ffi \
  -c "$cffi/src/c/_cffi_backend.c" -o "$objects/cffi.o"
clang "${flags[@]}" -I"$brotli/c/include" -c "$here/main.c" -o "$objects/main.o"

(cd "$work/python" && PYTHONPATH="$python/Lib" PYTHONDONTWRITEBYTECODE=1 ./python.exe -S "$here/pack.py" "$official" "$here/boot.py" "$here/core-modules.txt" "$work/pack")

# Only these names are looked up at run time: by curl_cffi's library (the Python API) and by
# PyCryptodome (its C functions).
{ nm -u "$official/_internal/curl_cffi/_wrapper.abi3.so" | grep -E '^_{1,2}Py' | sort -u
  for name in $crypto_sources; do clang "${crypto_flags[@]}" -fno-lto -c "$crypto/src/$name.c" -o "$work/plain.o"; nm -gU "$work/plain.o" | awk '{print $3}'; done | grep -v '^_PyInit_' | sort -u
} > "$work/exported"
printf '%s\n' 'include Makefile' 'kite-libs: ; @echo $(MODLIBS) $(LIBS) $(SYSLIBS)' > "$work/python/libs.mk"
(cd "$work/python"
 # shellcheck disable=SC2046
 clang "${target[@]}" -flto=thin -Os "$objects"/*.o libpython3.14.a $(make -s -f libs.mk kite-libs) -lffi -lz -framework CoreFoundation -framework SystemConfiguration \
   -Wl,-dead_strip -Wl,-no_warn_duplicate_libraries -Wl,-exported_symbols_list,"$work/exported" -Wl,-stack_size,1000000 \
   -Wl,-sectcreate,__PYMODS,__pack,"$work/pack" -Wl,-segprot,__PYMODS,r,r -o "$output")
