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
key="$(cat "$0" "$runner" "$thinner" | shasum -a 256 | cut -c1-16)-${archs// /-}"
# Upstream makefiles require a source path without spaces. Keep publication
# on the cache volume so two simultaneous builds can atomically pick a winner.
stage=$(mktemp -d /tmp/kite-video-build.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
ready=$(mktemp -d "$cache/.ready.XXXXXXXX")
trap 'rm -rf "$stage" "$ready"' EXIT

fetch() {
  curl --fail --location --silent --show-error --retry 3 "$1" -o "$stage/$2"
  (cd "$stage" && echo "$3  $2" | shasum -a 256 -c -)
}

if [ ! -d "$cache/$key" ]; then
  fetch https://github.com/yt-dlp/yt-dlp/releases/download/2026.11.23/yt-dlp_macos.zip extractor.zip 43fc87fc581f64b48c366ce20b9cacb9c2949cc1ac4b9eca56fe25ac52dbb63b
  fetch https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz ffmpeg.tar.xz 1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
  fetch https://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz lame.tar.gz ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e
  tar -xf "$stage/lame.tar.gz" -C "$stage"
  tools="$ready/tools"
  mkdir "$tools"
  unzip -q "$stage/extractor.zip" -d "$tools"
  mv "$tools/yt-dlp_macos" "$tools/yt-dlp"
  # The upstream zip materializes the framework's symlinks as duplicate files.
  py="$tools/_internal/Python.framework"
  rm -rf "$py/Versions/Current" "$py/Resources" "$py/Python" "$tools/_internal/Python"
  ln -s 3.14 "$py/Versions/Current"
  ln -s Versions/Current/Python "$py/Python"
  ln -s Versions/Current/Resources "$py/Resources"
  ln -s Python.framework/Python "$tools/_internal/Python"
  # yt-dlp's onedir bundle is universal2 (launcher + ~100 Python libraries, ~35 MB per foreign slice):
  # keep only Kite's architecture, so the Apple Silicon app has no Intel code and the Intel app no arm64.
  python3 -I "$thinner" "$tools" $archs
  tar -xf "$stage/ffmpeg.tar.xz" -C "$stage"
  src="$stage/ffmpeg-9.1"
  cp "$stage/lame-3.100/COPYING" "$tools/LAME-LICENSE.txt"
  cp "$src/COPYING.LGPLv2.1" "$tools/FFmpeg-LICENSE.txt"
  cat > "$tools/NOTICE.txt" <<'NOTICE'
Kite runs the following media tools as separate programs.
yt-dlp 2026.11.23: https://github.com/yt-dlp/yt-dlp/releases/tag/2026.11.23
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
       --disable-autodetect --disable-network --disable-doc --disable-debug --disable-x86asm --disable-everything --disable-ffplay \
       --enable-protocol=file,pipe --enable-demuxer=mov,matroska,ogg,mp3,mpegts,flv,aac,ac3,eac3,avi,asf,wav,flac,mpegps \
       --enable-muxer=mp4,ipod,matroska,webm,ogg,mp3,flac,wav,mpegts,adts \
       --enable-libmp3lame --enable-videotoolbox --enable-encoder=aac,libmp3lame,flac,pcm_s24le,h264_videotoolbox --enable-filter=aresample,scale \
       --enable-decoder=aac,aac_latm,ac3,eac3,mp3,opus,vorbis,flac,alac,h264,hevc,vp8,vp9,av1,mpeg4,mpeg2video,theora,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le --enable-parser=aac,h264,hevc,av1,opus,mpegaudio,ac3,vp9 --enable-bsf=aac_adtstoasc,extract_extradata,vp9_superframe,av1_metadata
     make -j"$(sysctl -n hw.ncpu)" ffmpeg ffprobe
     test -x qjs && test -x ffmpeg && test -x ffprobe) 3>&2 >"$stage/build.log" 2>&1
  done
  for bin in ffmpeg ffprobe qjs; do
    inputs=()
    for arch in $archs; do inputs+=("$stage/$arch/$bin"); done
    lipo -create "${inputs[@]}" -output "$tools/$bin"
  done
  # rename(2) publishes the complete directory even if another build finished first.
  python3 -I -c 'import os,sys
try: os.rename(sys.argv[1], sys.argv[2])
except OSError:
    if not os.path.isdir(sys.argv[2]): raise' "$tools" "$cache/$key"
fi
dest="$app/Contents/Resources/VideoTools"
ditto "$cache/$key" "$dest"
# Python 3.14 loads libffi callbacks on import, which can hang the signed
# Intel helper (CPython #160627). yt-dlp works without this optional module.
# Leave curl_cffi and its separate backend intact.
if [ "$archs" = x86_64 ]; then
  rm -f "$dest"/_internal/python3.14/lib-dynload/_ctypes.cpython-314-darwin.so
fi
sign() {
  local attempt
  for attempt in 1 2 3 4; do
    codesign --force --sign "$identity" ${sign_opts[@]+"${sign_opts[@]}"} "$1" && return 0
    sleep "$attempt"
  done
  return 1
}
sign_opts=("$@")
while IFS= read -r -d '' bin; do sign "$bin"; done < <(find "$dest" -type f \( -name '*.so' -o -name '*.dylib' \) -print0)
sign "$dest/_internal/Python.framework"
for bin in ffmpeg ffprobe; do sign "$dest/$bin"; done
qjs_entitlements="$stage/qjs.entitlements"
cat > "$qjs_entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>
PLIST
codesign --force --sign "$identity" ${sign_opts[@]+"${sign_opts[@]}"} --entitlements "$qjs_entitlements" "$dest/qjs"
# Library validation requires a real signing team. Local ad hoc builds have none.
if [ "$identity" = - ]; then codesign --force --sign - "$dest/yt-dlp"; else sign "$dest/yt-dlp"; fi
python3 -I - "$dest/yt-dlp" <<'PYHELPER'
import subprocess, sys
subprocess.run([sys.argv[1], "--ignore-config", "--no-plugin-dirs", "--version"], timeout=60, check=True)
PYHELPER
