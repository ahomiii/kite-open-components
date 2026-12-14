# Filter list inputs

`sources/` holds unmodified snapshots of the lists in BlockerKit's catalog
(`FilterCatalog` in `Sources/BlockerKit/FilterUpdater.swift`), fetched with
`bash scripts/blocker-build-data.sh --fetch`. `sources/SOURCES.json` records the
fetch date, URL, version and SHA-256 of each. The app checks for updates to these
lists hourly in the background (conditional GETs).

| File | List | Source | License |
|---|---|---|---|
| `adguard-base.txt` | AdGuard Base (EasyList + AdGuard English), Safari build | filters.adtidy.org/extension/safari/filters/2.txt | GPL-3.0 (AdGuard Filters); EasyList GPL-3.0-or-later / CC BY-SA 3.0 |
| `easyprivacy.txt` | EasyPrivacy, AdGuard's Safari build | filters.adtidy.org/extension/safari/filters/118.txt | GPL-3.0-or-later / CC BY-SA 3.0 (easylist.to) |
| `ublock-*.txt` | uBlock filters: Ads (with its `!#include`s), Privacy, Badware risks, Quick fixes, Unbreak | ublockorigin.github.io/uAssets/filters/ | GPL-3.0 (uAssets) |
| `peter-lowe.txt` | Peter Lowe’s ad and tracking server list, AdGuard's Safari build | filters.adtidy.org/extension/safari/filters/204.txt (pgl.yoyo.org) | free to use, see pgl.yoyo.org/adservers |
| `brave-firstparty.txt` | Brave First Party Adblock Filters (part of Brave Shields' defaults) | raw.githubusercontent.com/brave/adblock-lists/master/brave-lists/brave-firstparty.txt | MPL-2.0 (`LICENSE-Brave-adblock-lists-MPL-2.0.txt`) |
| `hufilter.txt` | Hufilter for AdGuard (Hungarian) | github.com/hufilter/hufilter (gh-pages) | CC BY 4.0 (`LICENSE-Hufilter-CC-BY-4.0.txt`) |
| `adguard-cname.txt` | AdGuard CNAME disguised trackers (first-party subdomains that are aliases of trackers), stored without the entries a listed parent host already covers (same rules) | raw.githubusercontent.com/AdguardTeam/cname-trackers/master/data/combined_disguised_trackers.txt | MIT (Adguard Software Ltd) |
| `ublock-cookies.txt` | uBlock filters – Cookie Notices; only its rules that refuse consent are used (`CookieRejectFilter`) | ublockorigin.github.io/uAssets/filters/annoyances-cookies.txt | GPL-3.0 (uAssets) |
| `brave-debounce.json` (not a filter list; copied to `Resources/Blocker/debounce.json`) | Brave's debounce rules: known tracking redirectors and where their destination is (`Debouncer`); Brave's own test rules (`dev-pages.brave.software`) left out | raw.githubusercontent.com/brave/adblock-lists/master/brave-lists/debounce.json (fetched 3 Dec 2026) | MPL-2.0 (`LICENSE-Brave-adblock-lists-MPL-2.0.txt`) |
| `easylist-cookie.txt` | EasyList Cookie List (cookie notices; a setting, on by default as in Brave) | filters.adtidy.org/extension/safari/filters/241.txt | GPL-3.0-or-later / CC BY-SA 3.0 |

`local-rules.txt` is Kite's own short supplement (fixes for Hungarian sites and
the Safari-compatible parts of a few Base rules). The GPL text is in
`LICENSE-AdGuardFilters-GPL-3.0.txt`; we use the GPL option of the dual-licensed
EasyList lists.

`scripts/blocker-build-data.sh` converts the `ads` lists (+ local rules) together
and the `cookies` list on its own with AdGuard's SafariConverterLib, shards the
result at WebKit's 150,000-rule limit, verifies every shard compiles in WebKit and
writes `Resources/Blocker/` plus `conversion-report.json` (counts per component).
The converted outputs are modified works of these lists.
