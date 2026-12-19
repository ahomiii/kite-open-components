# BlockerKit third-party code and data

Everything in this folder comes from ClamBlock
(`clamkit/apps-staging/SafariAdBlocker/code/vendor` and `code/filters`) and is
pinned to the versions in `PINNED_VERSIONS.json`. Each component keeps its own
license file next to it; the licenses that must ship with the app are copied to
`Resources/Blocker/licenses/` by `scripts/blocker-build-data.sh`.

| Folder | What | License | Ships in the app as |
|---|---|---|---|
| `SafariConverterLib/` | AdGuard SafariConverterLib 4.3.0 (`ContentBlockerConverter`, `FilterEngine` targets only; CLI, tests and the JS `Extension/` were dropped). Includes ClamBlock's local `$popup` resource-type patch. | GPL-3.0-only | compiled into the separate program `Contents/Helpers/kite-filter-tool` (`Tools/kite-filter-tool/`), never into Kite; source published with `scripts/stage-open-components.sh` |
| `PunycodeSwift/` | gumob/PunycodeSwift 3.0.0 | MIT | compiled code |
| `swift-psl/` | ameshkov/swift-psl 1.1.43, **patched** (see below); `data/` holds its PSL tries | MIT (code), MPL-2.0 (PSL data) | compiled code + `Blocker/psl/*.bin` |
| `AdGuardScriptlets/` | `@adguard/scriptlets` 2.4.2 `dist/scriptlets.corelibs.json` | GPL-3.0 | `Blocker/scriptlets.json.lzma` |
| `uBlockScriptlets/` | uBlock Origin 1.77.4 builtin scriptlets (`src/js/resources`), each function's source as uBO injects it, with names, aliases, dependencies, world and trust (`scriptlets.ubo.json`, written by `scripts/blocker-ubo-scriptlets.mjs`) | GPL-3.0 | `Blocker/scriptlets-ubo.json.lzma` |
| `FirefoxShims/` | Mozilla Firefox's SmartBlock shim for Optimizely (`browser/extensions/webcompat/shims/optimizely.js`, bug 1714431), unmodified; a stub of `window.optimizely` that sends nothing anywhere | MPL-2.0 | `Blocker/standins/optimizely.js`, BlockerKit's `optimizely.js` stand-in (`StandIn`, served in place of a blocked `cdn.optimizely.com` script); the file is its own source |
| `AdGuardExtendedCss/` | `@adguard/extended-css` 2.1.1 `dist/extended-css.min.js` | GPL-3.0 | `Blocker/extended-css.js.lzma` |
| `upstream-sources/` | Exact upstream source archives for the JS libraries (AdGuard's two, uBlock Origin's scriptlet sources) and the PSL source data (GPL "corresponding source"; not bundled) | GPL-3.0 / MPL-2.0 | — |
| `filters/` | Pinned snapshots of the filter lists BlockerKit ships (AdGuard Base, EasyPrivacy, uBlock filters, Peter Lowe’s, Brave First Party, Hufilter, EasyList Cookie) and Kite's local rules; see `filters/NOTICE.md` and `filters/conversion-report.json` | GPL-3.0 (AdGuard, uBlock, EasyList), MPL-2.0 (Brave), CC BY 4.0 (Hufilter) | `Blocker/native-*.json.lzma`, `Blocker/advanced*.txt.lzma` |

swift-argument-parser (only used by the converter's CLI) is intentionally not vendored.

## Local patches

- **swift-psl**: `PublicSuffixList.swift` no longer loads its tries through the
  SwiftPM resource bundle (`Bundle.module`), which does not resolve inside an
  `.app` assembled outside Xcode and would `fatalError`. It reads them, memory-mapped,
  from `PublicSuffixList.resourceDirectory` (set by BlockerKit) or
  `Bundle.main/Contents/Resources/Blocker/psl/`. The `.bin` files moved to `swift-psl/data/`.
  `ByteArraySuffixTrie` reads a trie in the mapped file instead of copying it into memory.
- **SafariConverterLib**: ClamBlock's vendored copy (which already carries the
  `native-popup-resource-type-with-document-fallback` patch) plus `max-rules-override`:
  `convertArray(..., maxRules:)` lets BlockerKit take more than 150,000 rules and shard
  them itself instead of losing the trailing exception rules.
  `badfilter-exact-options`: a `$badfilter` rule cancels only the rule with the same
  options (`NetworkRule.negatesBadfilter` did not compare `$third-party`, `$match-case`,
  `$important` or `$method`, so uBlock's `||chartbeat.com^$badfilter` also removed the
  `||chartbeat.com^$3p` rule that replaces it).
  `rules-for-domain`: `FilterEngine.rules(forPermittedDomain:)` returns the rules indexed under
  one exact domain (a domain-trie lookup), for uBlock Origin's `site>>` rules.
