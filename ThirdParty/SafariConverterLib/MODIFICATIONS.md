# Modifications to AdGuard SafariConverterLib

This tree is AdGuard SafariConverterLib 4.3.0 (upstream revision `7a2e93f0afa70479cc59985f332025236c3f0c39`,
https://github.com/AdguardTeam/SafariConverterLib), reduced to the `ContentBlockerConverter`
and `FilterEngine` targets (the CLI, tests and the JavaScript `Extension/` folder are not
used by Kite and were left out) and modified for Kite. Licensed under the GPL-3.0-only
(`LICENSE`). Kite uses it only inside the separate program `kite-filter-tool`.

The complete changes are in `kite-modifications.patch` (unified diff of `Sources/`
against the upstream revision). Staged for Kite 1.0.1 on 2026-12-19.

## Changes

- `native-popup-resource-type-with-document-fallback` (from ClamBlock): `$popup` rules get a
  resource type WebKit accepts, with a document fallback.
- `max-rules-override`: `convertArray(..., maxRules:)` lets the caller take more than 150,000
  WebKit rules and shard them itself.
- `generic-cosmetics-export`: `convertArray(..., exportGenericCosmetics:)` returns generic
  element-hiding selectors and their exceptions instead of WebKit's global stylesheet.
- `mapped-engine-index`: the FilterEngine index can be read memory-mapped.
- `badfilter-exact-options`: a `$badfilter` rule cancels only the rule with the same options
  (`$third-party`, `$match-case`, `$important`, `$method` are compared).
- `rules-for-domain`: `FilterEngine.rules(forPermittedDomain:)` returns the rules indexed under
  one exact domain.

## Modified files (date of last change)

- `Sources/ContentBlockerConverter/Compiler/BlockerEntryFactory.swift`: 2026-11-28
- `Sources/ContentBlockerConverter/Compiler/CompilationResult.swift`: 2026-11-29
- `Sources/ContentBlockerConverter/Compiler/Compiler.swift`: 2026-11-29
- `Sources/ContentBlockerConverter/ContentBlockerConverter.swift`: 2026-11-29
- `Sources/ContentBlockerConverter/ConversionResult.swift`: 2026-11-29
- `Sources/ContentBlockerConverter/Rules/CosmeticRule.swift`: 2026-12-08
- `Sources/ContentBlockerConverter/Rules/NetworkRule.swift`: 2026-12-01
- `Sources/ContentBlockerConverter/Rules/ScriptletParser.swift`: 2026-12-08
- `Sources/FilterEngine/FilterEngine.swift`: 2026-12-03
- `Sources/FilterEngine/FilterEngineSerialization.swift`: 2026-11-30
- `Sources/FilterEngine/Utils/ByteArrayTrie.swift`: 2026-11-30
