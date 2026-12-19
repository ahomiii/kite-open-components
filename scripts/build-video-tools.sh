#!/bin/bash
# Build the helpers for the architecture of Kite itself. Dependencies are pinned
# and cached outside the app. A failed/interrupted build never publishes a cache.
set -euo pipefail
app=$1
identity=$2
shift 2
cache=${KITE_VIDEO_CACHE:-"${KITE_SCRATCH_PATH:-.build}/kite-video"}
mkdir -p "$cache"
cache=$(cd "$cache" && pwd)
archs=$(lipo -archs "$app/Contents/MacOS/Kite")
runner="$(cd "$(dirname "$0")" && pwd)/video-quickjs.c"
thinner="$(cd "$(dirname "$0")" && pwd)/thin-archs.py"
both="$(cd "$(dirname "$0")" && pwd)/video-ffmpeg.c"
python="$(cd "$(dirname "$0")" && pwd)/video-python"  # yt-dlp as one program (build.sh there)
key="$(cat "$0" "$runner" "$thinner" "$both" "$python"/* | shasum -a 256 | cut -c1-16)-${archs// /-}"
# Upstream makefiles require a source path without spaces. Keep publication
# on the cache volume so two simultaneous builds can atomically pick a winner.
stage=$(mktemp -d /tmp/kite-video-build.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
ready=$(mktemp -d "$cache/.ready.XXXXXXXX")
trap 'rm -rf "$stage" "$ready"' EXIT

# KITE_VIDEO_ARCHIVES: a folder to keep the downloaded archives in (~150 MB) and take them from.
fetch() {
  local kept="${KITE_VIDEO_ARCHIVES:-}"
  [ -n "$kept" ] && [ -f "$kept/$2" ] && cp "$kept/$2" "$stage/$2" || curl --fail --location --silent --show-error --retry 3 "$1" -o "$stage/$2"
  (cd "$stage" && echo "$3  $2" | shasum -a 256 -c -)
  if [ -n "$kept" ] && [ ! -f "$kept/$2" ]; then mkdir -p "$kept"; cp "$stage/$2" "$kept/$2"; fi
}

if [ ! -d "$cache/$key" ]; then
  fetch https://github.com/yt-dlp/yt-dlp/releases/download/2026.11.23/yt-dlp_macos.zip extractor.zip 43fc87fc581f64b48c366ce20b9cacb9c2949cc1ac4b9eca56fe25ac52dbb63b
  fetch https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz ffmpeg.tar.xz 1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
  fetch https://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz lame.tar.gz ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
  fetch https://www.python.org/ftp/python/3.14.7/Python-3.14.7.tar.xz python.tar.xz 3b48dac8fb59f62eaa67ac83c1eb12bda1b7a08406dd286e252c11a66be27f81
  fetch https://github.com/openssl/openssl/releases/download/openssl-3.5.7/openssl-3.5.7.tar.gz openssl.tar.gz a8c0d28a529ca480f9f36cf5792e2cd21984552a3c8e4aa11a24aa31aeac98e8
  fetch https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz zstd.tar.gz eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3
  fetch https://files.pythonhosted.org/packages/cf/81/1546c983678a9b4e77cb4718eaedd1b2caf24a6cdbf1eb8775938d22aff7/brotli-1.2.1.tar.gz brotli.tar.gz 02b2f7b5a83485efe448a44ddf7983def05c3bb1dcf917d4f7154070260e13de
  fetch https://files.pythonhosted.org/packages/9e/ef/008a1939e372c06329a3fce4279c02f328488f3526744906eeec3da7ad5f/cffi-2.1.1.tar.gz cffi.tar.gz dd31f52ea1086513bb9df30f8fcee9b8918323ae067a3d5b78bc826a000712be
  fetch https://files.pythonhosted.org/packages/f3/c2/f5855412372e47d635599a97c00cfcf9fc40accac9436a11bf9ded19f859/pycryptodomex-3.24.2.tar.gz pycryptodomex.tar.gz e4dbc29e2575365d15e272f769329106277649aea081e2119cf43d66950f8f8f
  for source in lame python openssl zstd brotli cffi pycryptodomex; do tar -xf "$stage/$source".tar.* -C "$stage"; done
  tools="$ready/tools" official="$stage/official"
  mkdir -p "$tools/_internal/certifi"
  unzip -q "$stage/extractor.zip" -d "$official"
  mv "$official/yt-dlp_macos" "$official/yt-dlp"
  # yt-dlp's modules are packed into the program (video-python/pack.py). Files they read stay beside it:
  # curl_cffi's library (a browser's TLS handshake, for sites that ask for one), the certificates and
  # the solver scripts of YouTube's player. Package data is found through the .dist-info folders.
  for part in curl_cffi yt_dlp_ejs THIRD_PARTY_LICENSES.txt "$official"/_internal/*.dist-info; do
    ditto "$official/_internal/${part##*/}" "$tools/_internal/${part##*/}"
  done
  cp "$official/_internal/certifi/cacert.pem" "$tools/_internal/certifi/"
  # curl_cffi's library is universal: keep only Kite's architecture.
  python3 -I "$thinner" "$tools" $archs
  tar -xf "$stage/ffmpeg.tar.xz" -C "$stage"
  src="$stage/ffmpeg-9.1"
  cp "$stage/lame-3.100/COPYING" "$tools/LAME-LICENSE.txt"
  cp "$src/COPYING.LGPLv2.1" "$tools/FFmpeg-LICENSE.txt"
  cat > "$tools/NOTICE.txt" <<'NOTICE'
Kite runs the following media tools as separate programs.
yt-dlp 2026.11.23: https://github.com/yt-dlp/yt-dlp/releases/tag/2026.11.23 (packaged by Kite).
See _internal/THIRD_PARTY_LICENSES.txt for its bundled components.
FFmpeg 9.1: https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz (LGPL 2.1 or later).
LAME 3.100: https://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz (LGPL).
The FFmpeg and LAME license texts accompany this notice.
NOTICE
  # Local processing only. MP3 encoding uses the pinned static LAME library.
  # H.264 conversion uses the macOS VideoToolbox framework.
  for arch in $archs; do
    mkdir "$stage/$arch"
    (trap 'tail -40 "$stage/build.log" >&3' ERR
     cd "$stage/$arch"
     host=$arch; [ "$host" != arm64 ] || host=aarch64
     # Use the static encoder from this build even when Homebrew is installed.
     mkdir lame
     (cd lame
      CC=clang CFLAGS="-O2 -arch $arch -mmacosx-version-min=13.0" LDFLAGS="-arch $arch -mmacosx-version-min=13.0" \
        "$stage/lame-3.100/configure" --host="$host-apple-darwin" --disable-shared --enable-static --disable-frontend --disable-decoder --disable-nasm
      make -j"$(sysctl -n hw.ncpu)")
     mkdir -p include/lame
     cp "$stage/lame-3.100/include/lame.h" include/lame/
     cp lame/libmp3lame/.libs/libmp3lame.a .
     clang -O2 -arch "$arch" -mmacosx-version-min=13.0 "$runner" -framework JavaScriptCore -o qjs
     "$src/configure" --arch="$arch" --enable-cross-compile --target-os=darwin \
       --cc=clang --extra-cflags="-I./include -arch $arch -mmacosx-version-min=13.0" --extra-ldflags="-L. -arch $arch -mmacosx-version-min=13.0" \
       --disable-autodetect --disable-network --disable-doc --disable-debug --disable-x86asm --disable-everything --disable-ffplay --optflags=-Os \
       --enable-protocol=file,pipe --enable-demuxer=mov,matroska,ogg,mp3,mpegts,flv,aac,ac3,eac3,avi,asf,wav,flac,mpegps \
       --enable-muxer=mp4,ipod,matroska,matroska_audio,webm,ogg,mp3,flac,wav,mpegts,adts \
       --enable-libmp3lame --enable-videotoolbox --enable-encoder=aac,libmp3lame,flac,pcm_s24le,h264_videotoolbox --enable-filter=aresample,scale \
       --enable-decoder=aac,aac_latm,ac3,eac3,mp3,opus,vorbis,flac,alac,h264,hevc,vp8,vp9,av1,mpeg4,mpeg2video,theora,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le --enable-parser=aac,h264,hevc,av1,opus,mpegaudio,ac3,vp9 --enable-bsf=aac_adtstoasc,extract_extradata,vp9_superframe,av1_metadata
     # -Os: a quarter smaller, and video as fast as with -O3 (its inner loops are assembly or run in
     # VideoToolbox). Only converting sound got slower, so that keeps -O3.
     printf '%s\n' 'include Makefile' \
       'libavcodec/aac%.o libavcodec/opus/%.o libavcodec/psymodel.o libavcodec/flac%.o libswresample/%.o: CFLAGS += -O3' \
       'kite-objects: ; @echo $(OBJS-$(TOOL))' 'kite-libraries: ; @echo $(LDFLAGS) $(FF_DEP_LIBS) $(FF_EXTRALIBS)' > kite.mk
     make -f kite.mk -j"$(sysctl -n hw.ncpu)" ffmpeg ffprobe
     # One relocatable file per tool with only its renamed main function visible, then one program.
     for tool in ffmpeg ffprobe; do
       ld -r -arch "$arch" -alias _main "_${tool}_main" -exported_symbol "_${tool}_main" $(make -s -f kite.mk TOOL=$tool kite-objects) -o "only-$tool.o"
     done
     rm ffmpeg ffprobe
     clang -O2 "$both" only-ffmpeg.o only-ffprobe.o $(make -s -f kite.mk kite-libraries) -o ffmpeg
     strip -x ffmpeg
     "$python/build.sh" "$arch" "$stage" "$stage/$arch/yt-dlp-build" "$official" "$PWD/yt-dlp"
     test -x qjs && test -x ffmpeg && test -x yt-dlp) 3>&2 >"$stage/build.log" 2>&1
  done
  for bin in ffmpeg yt-dlp qjs; do
    inputs=()
    for arch in $archs; do inputs+=("$stage/$arch/$bin"); done
    lipo -create "${inputs[@]}" -output "$tools/$bin"
  done
  ln -s ffmpeg "$tools/ffprobe"
  # rename(2) publishes the complete directory even if another build finished first.
  python3 -I -c 'import os,sys
try: os.rename(sys.argv[1], sys.argv[2])
except OSError:
    if not os.path.isdir(sys.argv[2]): raise' "$tools" "$cache/$key"
fi
dest="$app/Contents/Resources/VideoTools"
ditto "$cache/$key" "$dest"
sign() {  # [codesign options] <file>; again after a pause when Apple's timestamp server fails
  local attempt
  for attempt in 1 2 3 4; do
    codesign --force --sign "$identity" ${sign_opts[@]+"${sign_opts[@]}"} "$@" && return 0
    sleep "$attempt"
  done
  return 1
}
curl="$dest/_internal/curl_cffi/_wrapper.abi3.so"
if [ -z "${KITE_NO_STRIP:-}" ]; then strip -no_code_signature_warning -x "$curl" "$dest/yt-dlp"; fi
sign_opts=("$@")
sign "$curl"
sign "$dest/ffmpeg"
qjs_entitlements="$stage/qjs.entitlements"
cat > "$qjs_entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>
PLIST
sign --entitlements "$qjs_entitlements" "$dest/qjs"
# Library validation requires a real signing team. Local ad hoc builds have none.
if [ "$identity" = - ]; then codesign --force --sign - "$dest/yt-dlp"; else sign "$dest/yt-dlp"; fi
# Run the signed program once, with checks of the C code linked into it and the files beside it
# (video-python/check.py, loaded as a plugin; the address is never reached).
mkdir -p "$stage/plugins/check/yt_dlp_plugins/extractor"
cp "$python/check.py" "$stage/plugins/check/yt_dlp_plugins/extractor/kitecheck.py"
"$dest/yt-dlp" --ignore-config --version
checked=$("$dest/yt-dlp" --ignore-config --plugin-dirs "$stage/plugins" --simulate --quiet --retries 0 http://127.0.0.1:1/ 2>"$stage/check.log" || true)
[ "$checked" = "kite-check ok" ] || { cat "$stage/check.log" >&2; echo "error: the packaged yt-dlp failed its checks" >&2; exit 1; }
