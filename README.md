# Blacksmith (`frumplethrall/Blacksmith`)

**Blacksmith** is the native macOS desktop app and update manager for running Windows games and native Apple Silicon Metal 4 applications on macOS — featuring one-click setup for **Blacksmith Forge** (Metal 4 Runtime), **Patrons** (Vulkan 1.4, DXVK, VKD3D-Proton, D3D8, Overlays, MetalFX upscalers), **Shelves** (Wine-Mono, Steamworks), **Wine 11.23 + MIT FEX-Emu**, and **Steam + NotProton**.

This repository is also the home of the canonical **[Blacksmith Official Masterlist](masterlist.json)** (`masterlist.json`), which keeps Blacksmith App, Forge Runtime, Developer SDK, all 11 official Patrons, Shelves, and Casts verified and up to date straight from GitHub Releases.

- **Current App Version:** `0.1.10.0` (4-part `M.A.F.P` versioning)
- **Target Platform:** Apple Silicon macOS (arm64, Metal 4)
- **Zero Copyleft Bundling:** Ships **zero** LGPL-2.1 Wine binaries and **zero** GPL-3.0 NotProton binaries—both download unmodified from their official upstream releases on user setup.

---

## How Blacksmith Fits Together

`Blacksmith.app` stays thin, signed, and self-contained at `/Applications/Blacksmith.app`, while all live, updatable components live cleanly inside **`~/Library/Application Support/Blacksmith/`**:

```mermaid
flowchart TD
    ML["masterlist.json + Release blacksmith-source.json\n(Verified HTTPS · SHA-256 · ABI Gen · Apple Codesign)"]
    APP["/Applications/Blacksmith.app\nSwiftUI / AppKit UI · Wine 11.23 Patches · MIT FEX-Emu"]
    DATA["~/Library/Application Support/Blacksmith/"]
    RT["Runtime/\n(Blacksmith.forge Metal 4 Engine)"]
    PAT["Patrons/\n(Drop-in *.patron Plugins)"]
    SHV["Shelves/\n(shelf_mono · shelf_steam · shelf_wine1123)"]
    RUN["Runners/BlacksmithWINE.app\n(Upstream Wine 11.23 + Local Patches + MIT FEX)"]
    SDK["SDK/\n(Optional Dev SDK from Blacksmith.sdk)"]
    STM["Steam.app + NotProton Hook\n(Steam Play Compatibility Mode)"]

    ML -. "First-launch & Refresh\nUpdate Checks" .-> APP
    APP -->|"1-Click Install / Update"| DATA
    DATA --> RT
    DATA --> PAT
    DATA --> SHV
    DATA --> RUN
    DATA --> SDK
    STM -->|"Launches games via\nRuntime/bin/bs_shopkeep_runner"| RT
    RT -->|"Loads enabled plugins"| PAT
    RT -->|"Stages DLLs & prefixes"| SHV
    RT -->|"Runs Windows .exe"| RUN
```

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
