# Kite 1.0.1 — open components

Kite is a closed-source macOS web browser. This folder is the complete corresponding source
of the free-software components Kite 1.0.1 (build 15) ships under the GPL or the LGPL,
with the scripts Kite uses to build them. Kite's own source code is not part of it, and is
not needed to build, change or replace any of these components.

| Part | What it is in Kite.app | License |
|---|---|---|
| `Tools/kite-filter-tool/`, `Package.swift` | `Contents/Helpers/kite-filter-tool`: a separate program that converts ad-blocking filter lists. Kite runs it and exchanges plain data with it (stdin/stdout; formats documented at the top of `main.swift`). Kite links none of its code. | GPL-3.0-only |
| `ThirdParty/SafariConverterLib/` | AdGuard SafariConverterLib 4.3.0 with Kite's changes (`MODIFICATIONS.md`, `kite-modifications.patch`), compiled into kite-filter-tool | GPL-3.0-only |
| `ThirdParty/PunycodeSwift/`, `ThirdParty/swift-psl/` | libraries kite-filter-tool uses (swift-psl patched to read its data from a folder; data in `swift-psl/data/`) | MIT; PSL data MPL-2.0 |
| `ThirdParty/AdGuardScriptlets/`, `ThirdParty/AdGuardExtendedCss/`, `ThirdParty/uBlockScriptlets/` | the builds of AdGuard Scriptlets 2.4.2, AdGuard ExtendedCss 2.1.1 and uBlock Origin 1.77.4's scriptlets that Kite injects into web pages (`Contents/Resources/Blocker/*.lzma`) | GPL-3.0 |
| `ThirdParty/upstream-sources/` | their unminified upstream sources (`ExtendedCss-2.1.1.tar.gz`, `Scriptlets-2.4.2.tar.gz`, `uBlock-1.77.4-scriptlets.tar.gz`) and the Public Suffix List source; see its README and `SOURCE_MANIFEST.json` | GPL-3.0 / MPL-2.0 |
| `injection-templates/` | the JavaScript Kite wraps around those libraries in the scripts it injects (exported from Kite 1.0.1; the libraries' code is replaced by `<marker>` comments) | GPL-3.0-only |
| `ThirdParty/filters/` | the filter-list snapshots Kite 1.0.1's bundled blocker data is built from, `local-rules.txt` (Kite's own rules) and `conversion-report.json` | per list: GPL-3.0, MPL-2.0, CC BY 4.0 (`filters/NOTICE.md`) |
| `scripts/blocker-ubo-scriptlets.mjs` | packs uBlock Origin's scriptlets into `scriptlets.ubo.json` from a uBlock checkout | GPL-3.0-only |
| `scripts/blocker-build-data.sh`, `scripts/blocker-recompress.sh` | how Kite builds `Contents/Resources/Blocker` from `ThirdParty/`; the conversion runs in kite-filter-tool | GPL-3.0-only |
| `scripts/build-video-tools.sh`, `scripts/video-ffmpeg.c`, `scripts/video-python/`, `scripts/thin-archs.py`, `video-tools/` | how Kite builds `Contents/Resources/VideoTools` (ffmpeg and ffprobe as one program with static LAME; yt-dlp as one program with Python), and the exact source archives: `ffmpeg-9.1.tar.xz`, `lame_3.100.orig.tar.gz`, `yt-dlp-2026.11.23.tar.gz`, and Python 3.14.7, OpenSSL 3.5.7, zstd 1.5.7, brotli 1.2.1, cffi 2.1.1 and PyCryptodome 3.24.2 (`SHA256SUMS`) | FFmpeg LGPL-2.1-or-later, LAME LGPL, yt-dlp Unlicense, Python PSF-2.0, OpenSSL Apache-2.0, zstd BSD-3-Clause, brotli MIT, cffi MIT-0, PyCryptodome public domain and BSD-2-Clause |
| `licenses/` | every license text | |

Staged from Kite source revision `047a776c` on 2026-12-19.

## Building kite-filter-tool

Requirements: macOS 13 or later, Swift 6 (Xcode 16 or later).

    swift build -c release
    .build/release/kite-filter-tool version

To use your build in Kite, replace `Kite.app/Contents/Helpers/kite-filter-tool` with it and
sign the app again (`codesign --force --deep --sign - Kite.app` for local use), or run Kite with
the environment variable `KITE_FILTER_TOOL=/path/to/kite-filter-tool`. Kite starts the tool when
it builds its blocker data: on the first launch, after a filter-list update, and when you change
your own rules.

The tool reads the Public Suffix List tries from `--psl <dir>` (Kite passes
`Contents/Resources/Blocker/psl`; the same files are in `ThirdParty/swift-psl/data/`). Try it:

    printf '{"bytes":14,"advanced":true,"genericCosmetics":false,"maxRules":null}\n||ads.example^' \
      | .build/release/kite-filter-tool convert --psl ThirdParty/swift-psl/data

## The media tools

`scripts/build-video-tools.sh` downloads and verifies the archives in `video-tools/`, builds LAME as a
static library and FFmpeg's `ffmpeg` / `ffprobe` against it with the configuration shown in the script
(linked as one program that looks at the name it is started with; `ffprobe` is a symbolic link), and places
them, yt-dlp and the license texts in `Contents/Resources/VideoTools`. `scripts/video-python/build.sh`
builds the yt-dlp program: Python and the C libraries above, linked statically, with the compiled Python
modules of yt-dlp's official macOS build packed inside (`pack.py` changes nothing in them but column numbers for tracebacks; the modules
left out are listed there). curl_cffi's library comes from the official build; `scripts/thin-archs.py` keeps
only the app's architecture (arm64 or x86_64) with `lipo`.
(The script also compiles `video-quickjs.c`, Kite's own small JavaScriptCore runner for yt-dlp, which
contains no third-party code and is not included here.) Replacing `ffmpeg`, `ffprobe` or `yt-dlp` in that
folder with your own builds works the same way as for kite-filter-tool.
