# Blacksmith (`frumplethrall/Blacksmith`)

[![Latest Release](https://img.shields.io/github/v/release/frumplethrall/Blacksmith?display_name=tag&label=Release)](https://github.com/frumplethrall/Blacksmith/releases/latest)

**Blacksmith** is the native macOS desktop control plane and canonical distribution registry for the Blacksmith Apple Silicon Metal 4 ecosystem.

Rather than shipping a monolithic bundle, `Blacksmith.app` remains a thin, signed macOS application that provisions, verifies, configures, and updates every runtime layer independently inside `~/Library/Application Support/Blacksmith/`. This repository also hosts the authoritative [`masterlist.json`](masterlist.json), which anchors release discovery, ABI compatibility, and cryptographic integrity checks across the core runtime, SDK, Patrons, and Shelves.

- **Platform:** Apple Silicon macOS (Metal 4)
- **Dependency Boundary:** Built strictly against an installed [Blacksmith SDK](https://github.com/frumplethrall/Blacksmith.sdk) with zero source dependency on `Blacksmith.forge`
- **Upstream Isolation:** Releases bundle zero LGPL-2.1 Wine binaries and zero GPL-3.0 NotProton binaries; upstream runtimes are fetched directly from their official releases during user-initiated provisioning

---

## How It Works

`Blacksmith.app` separates static application chrome in `/Applications` from mutable runtime state, plugins, recipes, and upstream runners in Application Support:

```mermaid
flowchart TD
    ML["masterlist.json + Release blacksmith-source.json\n(HTTPS · SHA-256 · ABI Gen · Codesign)"]
    APP["/Applications/Blacksmith.app\nControl Plane · MIT FEX-Emu"]
    VIN["Blacksmith.vineyard\n(On-Demand LGPL-2.1 Wine Patches & Driver)"]
    DATA["~/Library/Application Support/Blacksmith/"]
    RT["Runtime/\nBlacksmith.forge Metal 4 Runtime"]
    PAT["Patrons/\nDrop-in *.patron Plugins"]
    SHV["Shelves/\nDeclarative & Local Runner Recipes"]
    RUN["Runners/BlacksmithWINE.app\nUpstream Wine + Vineyard Patches + MIT FEX"]
    SDK["SDK/\nStandalone Blacksmith SDK"]
    STM["Steam.app + NotProton\nSteam Play Compatibility Tool"]

    ML -. "Version, ABI &\nDigest Verification" .-> APP
    VIN -. "Fetched On Demand\nDuring Wine Setup" .-> RUN
    APP -->|"Atomic Provisioning & Updates"| DATA
    DATA --> RT
    DATA --> PAT
    DATA --> SHV
    DATA --> RUN
    DATA --> SDK
    STM -->|"Launches via Shopkeep Runner"| RT
    RT -->|"Loads Enabled Plugins"| PAT
    RT -->|"Stages Prefix Recipes"| SHV
    RT -->|"Executes Guest Binaries"| RUN
```

- **Verified Update Pipeline:** On launch and refresh, Blacksmith reconciles [`masterlist.json`](masterlist.json) against each repository's release `blacksmith-source.json`, validating version ordering, ABI generation, SHA-256 checksums, and Apple code signatures before staging updates atomically.
- **Modular Runtime Composition:** Users control Patron load order, per-capability arbitration, declarative Shelves, hardware Temper presets, and Nibbler diagnostic archives (`.nibble`) from a single host interface without modifying application bundles.
- **Local Upstream Provisioning:** Wine support downloads official upstream Wine from WineHQ and [Blacksmith Vineyard](https://github.com/frumplethrall/Blacksmith.vineyard) (patches, `wineblacksmith` driver, and `lsteamclient` builders) on demand, applies the patch series locally, and pairs the resulting build with MIT-licensed FEX-Emu. Steam integration provisions unmodified upstream [NotProton](https://github.com/NotProtonNot/NotProton) on demand to register Blacksmith as a macOS Steam Play compatibility tool.
- **Zero-Coupling Implementation:** All manifest, installer, update, and diagnostic logic lives in pure-C23 modules built on Bellows, fronted by a thin SwiftUI/AppKit shell linked dynamically against `@rpath/blacksmith.bsmith`.

---

## Installation & Build

### Release Distribution
Download `Blacksmith-thin-macOS-arm64.dmg` from [Releases](https://github.com/frumplethrall/Blacksmith/releases), copy `Blacksmith.app` to `/Applications`, and run the prerequisite setup to provision the core runtime, Wine/FEX runner, Patrons, and Shelves.

### Building from Source
Requires Apple Silicon macOS with Xcode Command Line Tools and an installed [Blacksmith SDK](https://github.com/frumplethrall/Blacksmith.sdk) (`BLACKSMITH_SDK`, default `~/Library/Application Support/Blacksmith/SDK`):

```sh
make            # Build Blacksmith.app against the installed SDK
make audit test # Run structural, masterlist, and codesign audits + C23 unit tests
make dist-thin  # Package thin distributable DMG (zero Wine/NotProton bundled)
```

---

## Licensing

- **Blacksmith Desktop App Source (`frumplethrall/Blacksmith`):** [MIT License](LICENSE).
- **Bundled Blacksmith Forge Engine (`blacksmith.bsmith`):** The `blacksmith.bsmith` library bundled inside `Blacksmith.app` is [Blacksmith Forge](https://github.com/frumplethrall/Blacksmith.forge) and remains governed strictly by the [PolyForm Strict License 1.0.0](resources/FORGE_LICENSE.txt) (NOT the MIT License — open to inspect and run for personal and noncommercial use; redistribution or commercial use requires author permission).
- **FEX-Emu:** MIT License (`resources/FEX_MIT_LICENSE.txt`).
- **On-Demand Wine & Storefront Components (Never Bundled):** [Blacksmith Vineyard](https://github.com/frumplethrall/Blacksmith.vineyard) (LGPL-2.1-or-later — Wine patches, `wineblacksmith` driver, and `lsteamclient` helpers), upstream Wine (LGPL-2.1-or-later), and NotProton (GPL-3.0) are never shipped inside `Blacksmith.app` and are fetched on demand only when the user installs Wine or Steam Play support (see [NOTICE](NOTICE)).
- **Music:** "Shipyard" (shipyard.mod) by Dan Nicholson, from Star Control II, distributed with [The Ur-Quan Masters](https://sc2.sourceforge.net/). Copyright (C) 1992, 1993, 2002 Toys for Bob, Inc. or their respective creators. Licensed under [CC BY-NC-SA 2.5](https://creativecommons.org/licenses/by-nc-sa/2.5/). It is not covered by the app's MIT license.
