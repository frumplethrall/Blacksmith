# Blacksmith (`frumplethrall/Blacksmith`)

**Blacksmith** is the native macOS desktop control plane and canonical distribution registry for the Blacksmith Apple Silicon Metal 4 ecosystem.

Rather than shipping a monolithic bundle, `Blacksmith.app` remains a thin, signed macOS application that provisions, verifies, configures, and updates every runtime layer independently inside `~/Library/Application Support/Blacksmith/`. This repository also hosts the authoritative [`masterlist.json`](masterlist.json), which anchors release discovery, ABI compatibility, and cryptographic integrity checks across the core runtime, SDK, Patrons, and Shelves.

- **Version:** `0.1.10.0` (4-part `M.A.F.P` versioning, `BS_ABI_GEN = 4`)
- **Platform:** Apple Silicon macOS (`arm64`, Metal 4)
- **Dependency Boundary:** Built strictly against an installed [Blacksmith SDK](https://github.com/frumplethrall/Blacksmith.sdk) with zero source dependency on `Blacksmith.forge`
- **Upstream Isolation:** Releases bundle zero LGPL-2.1 Wine binaries and zero GPL-3.0 NotProton binaries; upstream runtimes are fetched directly from their official releases during user-initiated provisioning

---

## How It Works

`Blacksmith.app` separates static application chrome in `/Applications` from mutable runtime state, plugins, recipes, and upstream runners in Application Support:

```mermaid
flowchart TD
    ML["masterlist.json + Release blacksmith-source.json\n(HTTPS · SHA-256 · ABI Gen · Codesign)"]
    APP["/Applications/Blacksmith.app\nControl Plane · Wine 11.23 Patch Series · MIT FEX-Emu"]
    DATA["~/Library/Application Support/Blacksmith/"]
    RT["Runtime/\nBlacksmith.forge Metal 4 Runtime"]
    PAT["Patrons/\nDrop-in *.patron Plugins"]
    SHV["Shelves/\nDeclarative & Local Runner Recipes (shelf_mono · shelf_steam · shelf_wine1123)"]
    RUN["Runners/BlacksmithWINE.app\nUpstream Wine 11.23 + Local Patches + MIT FEX"]
    SDK["SDK/\nStandalone Blacksmith SDK"]
    STM["Steam.app + NotProton\nSteam Play Compatibility Tool"]

    ML -. "Version, ABI &\nDigest Verification" .-> APP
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
- **Local Upstream Provisioning:** Wine support downloads official upstream Wine `11.23` from WineHQ, applies Blacksmith's arm64/WoW64 patch series locally, and pairs it with MIT-licensed FEX-Emu. Steam integration provisions unmodified upstream [NotProton](https://github.com/NotProtonNot/NotProton) on demand to register Blacksmith as a macOS Steam Play compatibility tool.
- **Zero-Coupling Implementation:** All manifest, installer, update, and diagnostic logic lives in pure-C23 modules built on Bellows, fronted by a thin SwiftUI/AppKit shell linked dynamically against `@rpath/blacksmith.bsmith`.

---

## Getting Started (Players)

1. **Download `Blacksmith-thin-macOS-arm64.dmg`** from the [Releases](https://github.com/frumplethrall/Blacksmith/releases) page, open it, and drag **Blacksmith.app** straight into **Applications**.
2. **Open Blacksmith:** On launch, Blacksmith automatically checks the Masterlist for updates and shows a guided setup banner on **01 OVERVIEW** if any prerequisites are missing:
   - **Core Runtime (`Blacksmith.forge`):** One-click download into `~/Library/Application Support/Blacksmith/Runtime/`.
   - **Toolchain (for building Wine locally):** Point-and-click buttons on **04 RUNTIMES** to install Xcode Command Line Tools and `llvm-mingw`.
   - **Wine 11.23 + MIT FEX-Emu:** Downloads official upstream Wine `11.23` from WineHQ, applies Blacksmith's arm64/WoW64 patches locally, and stages MIT-licensed FEX-Emu into `~/Library/Application Support/Blacksmith/Runners/BlacksmithWINE.app`.
   - **Steam & NotProton:** Fetches official [NotProton](https://github.com/NotProtonNot/NotProton) on demand so macOS Steam unlocks Steam Play Compatibility Mode, then registers **Blacksmith** as your Steam compatibility tool.
3. **Install Patrons & Shelves:** Open **03 PATRONS** and **05 SHELVES** to install only the graphics drivers, overlays, and runtimes you want with one click (or drag-and-drop any `.patron` bundle).

---

## Inside the Desktop App (9 Tabs)

| Tab | What It Manages |
| :--- | :--- |
| **01 OVERVIEW** | Live Apple Silicon GPU/Metal 4 hardware summary, active Hardware Temper, guided prerequisite setup banner, and one-click Pre-Flight Launch Test |
| **02 BOOT ORDER** | Drag-and-drop Patron load priority (`patrons.conf`), enable/disable toggles, and per-capability `cap:` pinning |
| **03 PATRONS** | Browse, install, update, or remove official and custom `.patron` plugins (Vulkan 1.4, DXVK, VKD3D-Proton, D3D8, Display, GDI, Overlay, Spotify, DLSS, FSR, XeSS) |
| **04 RUNTIMES** | Manage the Core Metal 4 Runtime (`Blacksmith.forge`), Xcode CLT, `llvm-mingw`, and local Wine 11.23 + MIT FEX-Emu installation |
| **05 SHELVES** | Install and manage declarative runtime & storefront Shelves (`shelf_mono`, `shelf_steam`, `shelf_wine1123`) and Scene Casts (`vol.bsmith`) |
| **06 STORES** | Connect Steam, manage NotProton Steam Play unlock, and register/restore the Blacksmith Steam compatibility tool |
| **07 LOGS & CACHE** | Browse, refresh, and inspect crash-safe Nibbler **`.nibble`** diagnostic archives, configure dynamic **Nibbler & HUD hotkeys** (`hotkeys.conf`), and manage shader/PSO caches |
| **08 CONFIG** | Hot-configurable Universal Configuration Manager for Blacksmith folder paths (`blacksmith.conf`) and Windows GPU Temper presets |
| **09 DEVELOPER** | Install/update the standalone C23/C++20 **Blacksmith SDK** (`frumplethrall/Blacksmith.sdk`), test downward **Hardware Temper** presets (`apple_m1`..`apple_m5_max`), and toggle developer flags |

---

## Update Checks & Valid Sources

Every official repository (and any third-party Patron or Shelf repo) publishes a signed **`blacksmith-source.json`** manifest alongside its GitHub Release assets:

```mermaid
flowchart LR
    M["masterlist.json\n(Known-Good Repos)"] --> S["Release blacksmith-source.json\n(Version · ABI Gen · SHA-256)"]
    S --> V{"Verify Version,\nABI Gen & SHA-256"}
    V -->|"Newer & Compatible"| B["Yellow '!' Tab Badge\n+ 1-Click Update"]
    V -->|"Download & Codesign Check"| I["Atomic Install into\nApplication Support/Blacksmith/"]
```

Want your own custom `.patron` or Shelf repository to be recognized by Blacksmith? Add a `blacksmith-source.json` at your repo root and stamp it on release using `bs-source-audit` from [frumplethrall/Blacksmith.sdk](https://github.com/frumplethrall/Blacksmith.sdk) (see `docs/SOURCE_AND_MASTERLIST_SPEC.md`).

---

## Building, Auditing & Testing (Developers)

`BlacksmithApp` has **zero dependency on `Blacksmith.forge` source code**. It compiles strictly against an installed **Blacksmith SDK** (`BLACKSMITH_SDK`, default `~/Library/Application Support/Blacksmith/SDK`) and links dynamically against `@rpath/blacksmith.bsmith`.

### Architecture
- **Pure-C23 Core Modules (`include/` + `src/bs_app_*.c`):** `bs_app_vdf`, `bs_app_layers`, `bs_app_installer`, `bs_app_patrons`, `bs_app_runtime`, `bs_app_diagnostics`, `bs_app_dev`, `bs_app_updates` — 100% Bellows `bs_mem_*` / `bs_os_*`, zero mutable globals, zero Objective-C.
- **SwiftUI / AppKit Shell (`src/bs_app_*.swift`):** Thin macOS UI + CLI flags (`--status`, `--install`, `--uninstall`, `--patrons`, `--patrons-list`, `--warn-missing-cap`).

### Build Commands

```sh
# Build Blacksmith.app against an installed Blacksmith SDK (default ~/Library/Application Support/Blacksmith/SDK)
make

# Run structural audit (zero .m/.mm, zero mutable globals, UTIs, masterlist & codesign) + C23 unit tests
make audit test

# Build a thin distributable DMG (zero Wine/NotProton bundled)
make dist-thin
```

---

## Licensing

- **Blacksmith App & Forge:** See repository license and bundled `Resources/licenses/NOTICE.txt`.
- **FEX-Emu 2611.1:** MIT License (`resources/FEX_MIT_LICENSE.txt`).
- **Wine 11.23 (LGPL-2.1) & NotProton (GPL-3.0):** Never bundled in releases; downloaded unmodified from their official upstream releases when the user clicks Install.
