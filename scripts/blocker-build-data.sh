#!/bin/bash
# Regenerates Resources/Blocker/ (the filter data BlockerKit bundles) from the pinned
# inputs in ThirdParty/, with the same conversion code the online updater uses
# (Sources/BlockerKit/RuleBuilder.swift). Deterministic for the same inputs.
#
#   bash scripts/blocker-build-data.sh            # offline: pinned ThirdParty/filters/sources
#   bash scripts/blocker-build-data.sh --fetch    # NETWORK: refresh the pinned sources first
#
# Inputs (ThirdParty/filters/): sources/<id>.txt (one per catalog list, see
# FilterCatalog in Sources/BlockerKit/FilterUpdater.swift), sources/SOURCES.json
# (versions, hashes, fetch date), local-rules.txt (Kite's own fixes).
# Outputs (copied into Kite.app/Contents/Resources/Blocker/ by the app build):
#   manifest.json                 format 2: lists, hashes, rule counts, build date
#   native-<component>-<n>.json.lzma  WebKit content rule lists (each <= 150k rules,
#                                 every one verified to compile in WebKit)
#   starter-ads.json.lzma         what blocks while those compile for the first time (StarterList)
#   popup-<component>-<n>.json.lzma   their popup rules (shouldAllowPopup)
#   advanced.txt.lzma, advanced-cookies.txt.lzma  scriptlet / extended CSS rules
#   scriptlets.json.lzma, extended-css.js.lzma    AdGuard Scriptlets, ExtendedCss
#   scriptlets-ubo.json.lzma      uBlock Origin's own scriptlets (scripts/blocker-ubo-scriptlets.mjs)
#   local-rules.txt, psl/*.bin, standins/ (Firefox's shims), licenses/
# and ThirdParty/filters/conversion-report.json. Heavy (~1–2 GB peak while
# converting and compiling): run it on its own.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/blocker-package.sh"
TP="$ROOT/ThirdParty"
OUT="$ROOT/Resources/Blocker"

echo "== Building BlockerKitData (release)"
TOOL="$(blocker_build BlockerKitData)"
[ -x "$TOOL" ] || { echo "build failed"; exit 1; }

if [ "${1:-}" = "--fetch" ]; then
    echo "== Fetching the filter lists"
    "$TOOL" fetch "$TP/filters/sources"
fi

# The converter groups rules through dictionaries; with Swift's per-process hash seed the
# order (and so the files' hashes) changed from run to run. Fixed seed: same inputs, same output.
export SWIFT_DETERMINISTIC_HASHING=1

echo "== Packing BlockerKit data into $OUT"
mkdir -p "$OUT/psl" "$OUT/licenses"
"$TOOL" build "$TP" "$OUT"

cp "$TP/swift-psl/data/common.bin" "$TP/swift-psl/data/negated.bin" "$TP/swift-psl/data/asterisk.bin" "$OUT/psl/"
cp "$TP/filters/local-rules.txt" "$OUT/local-rules.txt"
# Brave's debounce rules (tracking redirectors skipped on navigation; BlockerKit's Debouncer).
cp "$TP/filters/brave-debounce.json" "$OUT/debounce.json"
# Stand-ins kept as files (MPL-2.0, unmodified): Firefox's SmartBlock shims (StandIn in BlockerKit).
mkdir -p "$OUT/standins"
cp "$TP/FirefoxShims/optimizely.js" "$OUT/standins/optimizely.js"
cp "$TP/filters/LICENSE-AdGuardFilters-GPL-3.0.txt" "$TP/filters/LICENSE-Hufilter-CC-BY-4.0.txt" \
   "$TP/filters/LICENSE-Brave-adblock-lists-MPL-2.0.txt" "$OUT/licenses/"
cp "$TP/filters/LICENSE-EasyList-GPL-3.0.txt" "$OUT/licenses/" 2>/dev/null || true
cp "$TP/AdGuardScriptlets/LICENSE" "$OUT/licenses/AdGuard-Scriptlets-GPL-3.0.txt"
cp "$TP/uBlockScriptlets/LICENSE" "$OUT/licenses/uBlock-Origin-GPL-3.0.txt"
cp "$TP/AdGuardExtendedCss/LICENSE" "$OUT/licenses/AdGuard-ExtendedCss-GPL-3.0.txt"
cp "$TP/SafariConverterLib/LICENSE" "$OUT/licenses/SafariConverterLib-GPL-3.0.txt"
cp "$TP/swift-psl/LICENSE" "$OUT/licenses/swift-psl-MIT.txt"
cp "$TP/Sparkle/LICENSE" "$OUT/licenses/Sparkle-MIT.txt"
cp "$TP/swift-psl/LICENSE-PublicSuffixList-data-MPL-2.0.txt" "$OUT/licenses/Public-Suffix-List-MPL-2.0.txt"
cp "$TP/PunycodeSwift/LICENSE" "$OUT/licenses/PunycodeSwift-MIT.txt"
cp "$TP/FirefoxShims/LICENSE" "$OUT/licenses/Firefox-shims-MPL-2.0.txt"
cp "$TP/NOTICE.md" "$OUT/licenses/NOTICE.md" 2>/dev/null || true
cp "$TP/filters/NOTICE.md" "$OUT/licenses/FILTERS-NOTICE.md" 2>/dev/null || true

# Smaller .lzma files, same contents (needs xz; see the script).
bash "$ROOT/scripts/blocker-recompress.sh" "$OUT"

du -sh "$OUT"
