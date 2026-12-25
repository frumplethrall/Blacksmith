#!/usr/bin/env python3
"""Blacksmith On-Demand Upstream Wine 11.23 + MIT FEX-Emu 2611.1 Provisioner.

Downloads unmodified upstream Wine 11.23 from WineHQ (dl.winehq.org), applies
Blacksmith.vineyard's on-demand wine-series.txt patches locally on the user's Mac, builds
and packages BlacksmithWINE.app into <app-data-dir>/Runners/BlacksmithWINE.app
with Blacksmith's bundled MIT FEX-Emu 2611.1 binaries, stages Blacksmith's
runtime bridge overlay, and registers <app-data-dir>/Shelves/shelf_wine1123.

ZERO bundled Wine binaries or LGPL patches in Blacksmith.app; ZERO hardcoded user paths.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

WINE_VERSION = "11.23"
VINEYARD_VERSION = "11.23.1"
WINE_UPSTREAM_URL = f"https://dl.winehq.org/wine/source/11.x/wine-{WINE_VERSION}.tar.xz"
WINE_TARBALL_NAME = f"wine-{WINE_VERSION}.tar.xz"
VINEYARD_TARBALL_NAME = f"Blacksmith-Vineyard-{VINEYARD_VERSION}.tar.gz"
VINEYARD_URL = (
    f"https://github.com/frumplethrall/Blacksmith.vineyard/releases/latest/download/"
    f"{VINEYARD_TARBALL_NAME}"
)
LLVM_MINGW_TAG = "20261117"
LLVM_MINGW_NAME = f"llvm-mingw-{LLVM_MINGW_TAG}-ucrt-macos-universal"
LLVM_MINGW_URL = (
    f"https://github.com/mstorsjo/llvm-mingw/releases/download/"
    f"{LLVM_MINGW_TAG}/{LLVM_MINGW_NAME}.tar.xz"
)
WINE_BREW_REQUIRED_DYLIBS = (
    ("freetype", "libfreetype.6.dylib"),
    ("gnutls", "libgnutls.30.dylib"),
    ("sdl2", "libSDL2-2.0.0.dylib"),
)
WINE_BREW_OPTIONAL_DYLIBS = (
    ("gstreamer", "libgstreamer-1.0.0.dylib"),
    ("ffmpeg", "libavcodec.*.dylib"),
    ("libusb", "libusb-1.0.0.dylib"),
)


def log(msg: str) -> None:
    print(msg, flush=True)


def run_step(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> None:
    log(f"+ {' '.join(cmd)}")
    proc = subprocess.run(cmd, cwd=str(cwd) if cwd else None, env=env)
    if proc.returncode != 0:
        raise RuntimeError(f"Command failed (exit {proc.returncode}): {' '.join(cmd)}")


def resolve_cfg_dir(app_data: Path, conf_key: str, env_key: str, sub: str) -> Path:
    val = ""
    conf = app_data / "Config" / "blacksmith.conf"
    if conf.is_file():
        for raw in conf.read_text(encoding="utf-8", errors="replace").splitlines():
            ln = raw.split("#", 1)[0].strip()
            if "=" in ln:
                k, v = ln.split("=", 1)
                if k.strip().lower() == conf_key and v.strip():
                    val = v.strip()
    def_root = (Path.home() / "Library" / "Application Support" / "Blacksmith").resolve()
    env_root = os.environ.get("BLACKSMITH_DIR") or os.environ.get("BLACKSMITH_APP_DATA_DIR") or ""
    if (app_data.expanduser().resolve() == def_root or
            (bool(env_root) and Path(env_root).expanduser().resolve() == app_data.expanduser().resolve())) and os.environ.get(env_key):
        val = os.environ[env_key]
    return Path(val).expanduser() if val else (app_data / sub)


def find_llvm_mingw_bin(explicit: Path | None, app_data: Path | None = None) -> Path | None:
    candidates: list[Path] = []
    if explicit:
        candidates.append(explicit)
        candidates.append(explicit / "bin")
    env_dir = os.environ.get("BLACKSMITH_LLVM_MINGW_DIR", "")
    if env_dir:
        p = Path(env_dir)
        candidates.extend([p, p / "bin"])
    if app_data:
        candidates.append(resolve_cfg_dir(app_data, "cache_dir", "BLACKSMITH_CACHE_DIR", "Cache") / "wine-build" / "llvm-mingw" / "bin")
    which = shutil.which("arm64ec-w64-mingw32-gcc")
    if which:
        candidates.append(Path(which).parent)
    for base in (
        Path("/opt/llvm-mingw/bin"),
        Path("/opt/homebrew/opt/llvm-mingw/bin"),
        Path("/usr/local/opt/llvm-mingw/bin"),
    ):
        candidates.append(base)
    for c in candidates:
        if (c / "arm64ec-w64-mingw32-gcc").is_file() and (c / "i686-w64-mingw32-gcc").is_file():
            return c
    return None


def ensure_llvm_mingw_bin(work_root: Path, explicit: Path | None, app_data: Path) -> Path:
    existing = find_llvm_mingw_bin(explicit, app_data)
    if existing:
        return existing
    dest_dir = work_root / "llvm-mingw"
    dest_bin = dest_dir / "bin"
    if (dest_bin / "arm64ec-w64-mingw32-gcc").is_file() and (dest_bin / "i686-w64-mingw32-gcc").is_file():
        return dest_bin
    tarball = work_root / f"{LLVM_MINGW_NAME}.tar.xz"
    if not tarball.is_file():
        log(f"[0/5] Downloading official mstorsjo/llvm-mingw ({LLVM_MINGW_TAG} macOS universal)...")
        tmp_tb = tarball.with_suffix(".xz.part")
        run_step(["curl", "-fL", "--progress-bar", "-o", str(tmp_tb), LLVM_MINGW_URL])
        tmp_tb.replace(tarball)
    stage = work_root / ".llvm-mingw.stage"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True)
    log(f"[0/5] Extracting {LLVM_MINGW_NAME} into {dest_dir}...")
    run_step(["tar", "-xJf", str(tarball), "--strip-components=1", "-C", str(stage)])
    if dest_dir.exists():
        shutil.rmtree(dest_dir)
    stage.replace(dest_dir)
    if not (dest_bin / "arm64ec-w64-mingw32-gcc").is_file():
        raise RuntimeError(f"Downloaded llvm-mingw missing arm64ec-w64-mingw32-gcc in {dest_bin}")
    return dest_bin


def find_brew() -> Path | None:
    for cand in (Path("/opt/homebrew/bin/brew"), Path("/usr/local/bin/brew")):
        if cand.is_file() and os.access(cand, os.X_OK):
            return cand
    w = shutil.which("brew")
    return Path(w) if w else None


def detect_brew_prefix(brew: Path | None) -> Path:
    if brew:
        try:
            out = subprocess.check_output([str(brew), "--prefix"], text=True, stderr=subprocess.DEVNULL).strip()
            if out and Path(out).is_dir():
                return Path(out)
        except Exception:
            pass
    return Path("/opt/homebrew") if Path("/opt/homebrew/lib").is_dir() else Path("/usr/local")


def parse_bison_major(version_text: str) -> int:
    m = re.search(r"(?:GNU Bison\)\s*|\bbison\b[^\d]*)(\d+)\.", version_text, re.IGNORECASE)
    return int(m.group(1)) if m else 0


def find_bison3(brew_prefix: Path) -> Path | None:
    cands = [brew_prefix / "opt/bison/bin/bison", Path("/opt/homebrew/opt/bison/bin/bison"), Path("/usr/local/opt/bison/bin/bison")]
    if w := shutil.which("bison"):
        cands.append(Path(w))
    for c in dict.fromkeys(cands):
        if not (c.is_file() and os.access(c, os.X_OK)):
            continue
        try:
            out = subprocess.check_output([str(c), "--version"], text=True, stderr=subprocess.STDOUT)
            if parse_bison_major(out) >= 3:
                return c
        except Exception:
            pass
    return None


def find_pkgconf(brew_prefix: Path) -> Path | None:
    for name in ("pkg-config", "pkgconf"):
        for base in (brew_prefix / "bin", Path("/opt/homebrew/bin"), Path("/usr/local/bin")):
            if (cand := base / name).is_file() and os.access(cand, os.X_OK):
                return cand
        if w := shutil.which(name):
            return Path(w)
    return None


def probe_wine_brew_deps() -> dict[str, object]:
    brew = find_brew()
    prefix = detect_brew_prefix(brew)
    lib_dir = prefix / "lib"
    bison3, pkgconf = find_bison3(prefix), find_pkgconf(prefix)
    missing_req = [*([] if bison3 else ["bison"]), *([] if pkgconf else ["pkgconf"])]
    missing_req += [f for f, pat in WINE_BREW_REQUIRED_DYLIBS if not list(lib_dir.glob(pat))]
    missing_opt = [f for f, pat in WINE_BREW_OPTIONAL_DYLIBS if not list(lib_dir.glob(pat))]
    return {
        "brew": brew, "brew_prefix": prefix, "bison3": bison3, "pkgconf": pkgconf,
        "missing_required": missing_req, "missing_optional": missing_opt,
    }


def ensure_wine_brew_deps(include_optional: bool = True) -> dict[str, object]:
    info = probe_wine_brew_deps()
    missing_req: list[str] = list(info["missing_required"])  # type: ignore[arg-type]
    missing_opt: list[str] = list(info["missing_optional"])  # type: ignore[arg-type]
    to_install = missing_req + (missing_opt if include_optional else [])
    if not to_install:
        log("[0/6] All Wine Homebrew build & runtime dependencies are already installed.")
        return info
    brew = info["brew"]
    if not brew:
        raise RuntimeError(
            "Missing required Wine dependencies ("
            + ", ".join(missing_req or to_install)
            + ") and Homebrew (brew) is not installed. Install Homebrew first, then click 'Install Wine Dependencies'."
        )
    log(f"[0/6] Installing missing Wine dependencies via Homebrew: {' '.join(to_install)}...")
    env = os.environ.copy()
    env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    run_step([str(brew), "install", *to_install], env=env)
    after = probe_wine_brew_deps()
    still_req: list[str] = list(after["missing_required"])  # type: ignore[arg-type]
    if still_req:
        raise RuntimeError(f"Required Wine dependencies still missing after brew install: {', '.join(still_req)}")
    return after


def ensure_vineyard_bundle(work_root: Path, dst_dir: Path, explicit_dir: Path | None,
                           explicit_tarball: Path | None) -> Path:
    env_dir = os.environ.get("BLACKSMITH_VINEYARD_DIR", "")
    src_dir = explicit_dir or (Path(env_dir) if env_dir else None)
    if src_dir is not None:
        if not (src_dir / "patches" / "wine-series.txt").is_file():
            raise RuntimeError(f"Invalid Blacksmith.vineyard dir: {src_dir}")
        return src_dir
    tarball = explicit_tarball or (work_root / VINEYARD_TARBALL_NAME)
    if not tarball.is_file():
        log(f"[1b/6] Downloading Blacksmith Vineyard ({VINEYARD_VERSION}) from {VINEYARD_URL}...")
        tmp_tb = tarball.with_suffix(".gz.part")
        run_step(["curl", "-fL", "--progress-bar", "-o", str(tmp_tb), VINEYARD_URL])
        tmp_tb.replace(tarball)
    if dst_dir.exists():
        shutil.rmtree(dst_dir)
    dst_dir.mkdir(parents=True)
    run_step(["tar", "-xzf", str(tarball), "-C", str(dst_dir)])
    for req in ("patches/wine-series.txt", "scripts/bs_build_lsteamclient.py",
                "scripts/package_blacksmith_wine_app.py", "drv/aarch64-unix/wineblacksmith.so"):
        if not (dst_dir / req).is_file():
            raise RuntimeError(f"Blacksmith Vineyard bundle missing: {req}")
    return dst_dir


def check_prereqs(setup_dir: Path, llvm_mingw: Path | None, app_data: Path) -> tuple[bool, list[str], Path | None]:
    missing: list[str] = []
    for tool in ("clang", "clang++", "flex", "curl", "tar", "patch", "make", "codesign", "otool", "install_name_tool"):
        if not shutil.which(tool):
            missing.append(f"Missing CLI tool: {tool} (install Xcode Command Line Tools: xcode-select --install)")
    mingw_bin = find_llvm_mingw_bin(llvm_mingw, app_data)
    for fex_name in ("libwow64fex.dll", "libwow64fex.so", "libarm64ecfex.dll", "libarm64ecfex.so"):
        if not (setup_dir / "fex" / fex_name).is_file():
            missing.append(f"Missing MIT FEX binary: {setup_dir / 'fex' / fex_name}")
    return (len(missing) == 0, missing, mingw_bin)


def apply_bridge_and_shelf(app_data: Path, runtime_bin: Path, fex_dir: Path, wine_app: Path,
                           lsteamclient_so: Path | None = None,
                           vineyard_drv: Path | None = None) -> None:
    cx = wine_app / "Contents" / "SharedSupport" / "CrossOver"
    wine_lib = cx / "lib" / "wine"
    unix_dir = wine_lib / "aarch64-unix"
    a64_win = wine_lib / "aarch64-windows"
    i386_win = wine_lib / "i386-windows"
    for d in (unix_dir, a64_win, i386_win):
        d.mkdir(parents=True, exist_ok=True)

    drv_src = vineyard_drv if (vineyard_drv and vineyard_drv.is_dir()) else (runtime_bin / "drv")
    log("[Bridge] Staging Blacksmith runtime bridge + Vineyard driver + MIT FEX into BlacksmithWINE.app...")
    copies = [
        (runtime_bin / "bs_forge_ingress.so", unix_dir / "bs_forge_ingress.so"),
        (runtime_bin / "blacksmith.bsmith", unix_dir / "blacksmith.bsmith"),
        (drv_src / "aarch64-unix" / "wineblacksmith.so", unix_dir / "wineblacksmith.so"),
        (drv_src / "aarch64-windows" / "wineblacksmith.drv", a64_win / "wineblacksmith.drv"),
        (drv_src / "i386-windows" / "wineblacksmith.drv", i386_win / "wineblacksmith.drv"),
    ]
    for src, dst in copies:
        if src.is_file():
            shutil.copy2(src, dst)
    if drv_src.is_dir():
        cached_drv = resolve_cfg_dir(app_data, "wine_dir", "BLACKSMITH_WINE_DIR", "Runners") / "drv"
        for rel in ("aarch64-unix/wineblacksmith.so", "aarch64-windows/wineblacksmith.drv",
                    "i386-windows/wineblacksmith.drv", "x86_64-windows/wineblacksmith.drv"):
            if (s := drv_src / rel).is_file():
                d = cached_drv / rel; d.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(s, d)
    for sub, dst_dir in (("arm64ec", a64_win), ("i386", i386_win)):
        sdir = runtime_bin / sub
        if sdir.is_dir():
            for item in sdir.iterdir():
                if item.is_file():
                    shutil.copy2(item, dst_dir / item.name)
    for fn, dst_dir in (
        ("libwow64fex.so", unix_dir),
        ("libarm64ecfex.so", unix_dir),
        ("libwow64fex.dll", a64_win),
        ("libarm64ecfex.dll", a64_win),
    ):
        src = fex_dir / fn
        if src.is_file():
            shutil.copy2(src, dst_dir / fn)
    if (fex_dir / "libwow64fex.dll").is_file():
        shutil.copy2(fex_dir / "libwow64fex.dll", a64_win / "xtajit.dll")
    if (fex_dir / "libarm64ecfex.dll").is_file():
        shutil.copy2(fex_dir / "libarm64ecfex.dll", a64_win / "xtajit64.dll")
    if lsteamclient_so is not None:
        if not lsteamclient_so.is_file():
            raise RuntimeError(f"Missing built guest_window lsteamclient.so: {lsteamclient_so}")
        shutil.copy2(lsteamclient_so, unix_dir / "lsteamclient.so")

    for macho in (unix_dir / "bs_forge_ingress.so", unix_dir / "blacksmith.bsmith",
                  unix_dir / "wineblacksmith.so", unix_dir / "libwow64fex.so",
                  unix_dir / "libarm64ecfex.so"):
        if macho.is_file():
            subprocess.run(["codesign", "--force", "--sign", "-", str(macho)], check=False)
    subprocess.run(["codesign", "--force", "--sign", "-", str(wine_app)], check=False)

    shelf_dir = resolve_cfg_dir(app_data, "shelves_dir", "BLACKSMITH_SHELVES_DIR", "Shelves") / "shelf_wine1123"
    shelf_dir.mkdir(parents=True, exist_ok=True)
    shelf_conf = (
        "# Blacksmith Managed Runner Shelf: Wine 11.23 + MIT FEX-Emu 2611.1\n"
        "id = shelf_wine1123\n"
        "title = Wine 11.23 + FEX-Emu 2611.1 (BlacksmithWINE)\n"
        "family = wine\n"
        f"version = {VINEYARD_VERSION}\n"
        "kind = runner\n"
        "default = 1\n"
        "abi = x86,x64,guest_window\n"
        "forbids_abi = arm64_x18,arm64ec_x18\n"
        f"root = {cx}\n"
        "loader = lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine\n"
        "wineserver = bin/wineserver\n"
    )
    (shelf_dir / "shelf.conf").write_text(shelf_conf, encoding="utf-8")
    log(f"[OK] Registered runner Shelf -> {shelf_dir / 'shelf.conf'}")


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="bs-wine-selftest-") as td:
        root = Path(td)
        ad, rt, fex, app = root / "AppData", root / "rt", root / "fex", root / "BlacksmithWINE.app"
        vsrc, vtb, lsc = root / "vsrc", root / "vineyard.tar.gz", root / "lsteamclient.so"
        rt.mkdir(); fex.mkdir(); lsc.write_bytes(b"MOCK_LSC")
        for rel in ("patches/wine-series.txt", "scripts/bs_build_lsteamclient.py",
                    "scripts/package_blacksmith_wine_app.py", "drv/aarch64-unix/wineblacksmith.so"):
            p = vsrc / rel; p.parent.mkdir(parents=True, exist_ok=True); p.write_bytes(b"MOCK_VINEYARD")
        run_step(["tar", "-czf", str(vtb), "-C", str(vsrc), "patches", "scripts", "drv"])
        vroot = ensure_vineyard_bundle(root, root / "vdst", None, vtb)
        apply_bridge_and_shelf(ad, rt, fex, app, lsteamclient_so=lsc, vineyard_drv=vroot / "drv")
        unix_dir = app / "Contents" / "SharedSupport" / "CrossOver" / "lib" / "wine" / "aarch64-unix"
        assert (unix_dir / "lsteamclient.so").read_bytes() == b"MOCK_LSC"
        assert (unix_dir / "wineblacksmith.so").read_bytes() == b"MOCK_VINEYARD"
        assert (ad / "Runners" / "drv" / "aarch64-unix" / "wineblacksmith.so").read_bytes() == b"MOCK_VINEYARD"
        assert (ad / "Shelves" / "shelf_wine1123" / "shelf.conf").is_file()
    assert parse_bison_major("bison (GNU Bison) 2.3") == 2
    assert parse_bison_major("bison (GNU Bison) 3.8.2") == 3
    assert parse_bison_major("not bison") == 0
    dep_info = probe_wine_brew_deps()
    assert isinstance(dep_info["missing_required"], list) and isinstance(dep_info["missing_optional"], list)
    log("[PASS] bs_setup_wine self-test verified (Vineyard bundle + drv/lsteamclient overlay + shelf_wine1123 + dep probes)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--app-data-dir", type=Path, default=None)
    ap.add_argument("--runtime-bin", type=Path, default=None)
    ap.add_argument("--setup-dir", type=Path, default=Path(__file__).resolve().parent)
    ap.add_argument("--llvm-mingw-dir", type=Path, default=None)
    ap.add_argument("--tarball", type=Path, default=None)
    ap.add_argument("--vineyard-dir", type=Path, default=None)
    ap.add_argument("--vineyard-tarball", type=Path, default=None)
    ap.add_argument("--jobs", type=int, default=max(2, os.cpu_count() or 4))
    ap.add_argument("--check-only", action="store_true")
    ap.add_argument("--install-deps-only", action="store_true")
    ap.add_argument("--install-llvm-mingw-only", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()
    if args.install_deps_only:
        ensure_wine_brew_deps(include_optional=True)
        log("DONE: Wine 11.23 Homebrew build & runtime dependencies are installed and ready.")
        return 0
    if not (args.app_data_dir and args.runtime_bin):
        raise RuntimeError("--app-data-dir and --runtime-bin are required")

    if args.install_llvm_mingw_only:
        for tool in ("curl", "tar"):
            if not shutil.which(tool):
                log(f"[ERROR] Missing CLI tool: {tool}")
                return 1
        work_root = resolve_cfg_dir(args.app_data_dir, "cache_dir", "BLACKSMITH_CACHE_DIR", "Cache") / "wine-build"
        work_root.mkdir(parents=True, exist_ok=True)
        mingw_bin = ensure_llvm_mingw_bin(work_root, args.llvm_mingw_dir, args.app_data_dir)
        log(f"DONE: mstorsjo/llvm-mingw ({LLVM_MINGW_TAG}) ready at {mingw_bin}")
        return 0

    ok, missing, mingw_bin = check_prereqs(args.setup_dir, args.llvm_mingw_dir, args.app_data_dir)
    dep_info = probe_wine_brew_deps()
    req_missing: list[str] = list(dep_info["missing_required"])  # type: ignore[arg-type]
    opt_missing: list[str] = list(dep_info["missing_optional"])  # type: ignore[arg-type]
    if args.check_only:
        if req_missing and not dep_info["brew"]:
            missing.append(f"Missing Homebrew and Wine deps ({', '.join(req_missing)})")
            ok = False
        if ok:
            dep_note = "wine-deps=ready" if not req_missing else f"auto-installs via brew: {','.join(req_missing)}"
            if opt_missing:
                dep_note += f" (optional media: {','.join(opt_missing)})"
            mingw_note = f"llvm-mingw={mingw_bin}" if mingw_bin else f"auto-fetches llvm-mingw {LLVM_MINGW_TAG}"
            log(f"OK: toolchain ready ({mingw_note}; {dep_note})")
            return 0
        for m in missing:
            log(f"MISSING: {m}")
        return 1
    if not ok:
        for m in missing:
            log(f"[ERROR] {m}")
        return 1

    dep_info = ensure_wine_brew_deps(include_optional=True)
    brew_prefix = Path(str(dep_info["brew_prefix"]))
    work_root = resolve_cfg_dir(args.app_data_dir, "cache_dir", "BLACKSMITH_CACHE_DIR", "Cache") / "wine-build"
    work_root.mkdir(parents=True, exist_ok=True)
    mingw_bin = ensure_llvm_mingw_bin(work_root, args.llvm_mingw_dir, args.app_data_dir)
    tarball = args.tarball if args.tarball else (work_root / WINE_TARBALL_NAME)

    if not tarball.is_file():
        log(f"[1/6] Downloading upstream Wine {WINE_VERSION} from {WINE_UPSTREAM_URL}...")
        tmp_tb = tarball.with_suffix(".xz.part")
        run_step(["curl", "-fL", "--progress-bar", "-o", str(tmp_tb), WINE_UPSTREAM_URL])
        tmp_tb.replace(tarball)
    else:
        log(f"[1/6] Using cached upstream Wine {WINE_VERSION} tarball: {tarball}")

    # Wine's GNU Autoconf/Makefile build fails when srcdir, builddir, or PATH entries
    # contain whitespace (e.g. "~/Library/Application Support/..."). Keep downloaded
    # tarballs and llvm-mingw cached under app_data_dir, but run extraction, patching,
    # configure, and make inside a space-free temporary workspace.
    tmp_build_root = Path(tempfile.mkdtemp(prefix=f"bs-wine-{WINE_VERSION}-"))
    try:
        src_dir = tmp_build_root / f"wine-{WINE_VERSION}-src"
        bld_dir = tmp_build_root / f"wine-{WINE_VERSION}-build"
        src_dir.mkdir(parents=True)
        bld_dir.mkdir(parents=True)

        effective_mingw_bin = mingw_bin
        if " " in str(mingw_bin):
            mingw_link = tmp_build_root / "llvm-mingw"
            mingw_link.symlink_to(mingw_bin.parent)
            effective_mingw_bin = mingw_link / "bin"

        vineyard_root = ensure_vineyard_bundle(
            work_root, tmp_build_root / "vineyard", args.vineyard_dir, args.vineyard_tarball
        )
        log(f"[2/6] Extracting upstream Wine {WINE_VERSION} and applying Blacksmith Vineyard patches...")
        run_step(["tar", "-xJf", str(tarball), "--strip-components=1", "-C", str(src_dir)])

        patches_dir = vineyard_root / "patches"
        series_lines = [
            ln.strip()
            for ln in (patches_dir / "wine-series.txt").read_text(encoding="utf-8").splitlines()
            if ln.strip() and not ln.strip().startswith("#")
        ]
        for idx, pname in enumerate(series_lines, 1):
            pfile = patches_dir / pname
            if not pfile.is_file():
                raise RuntimeError(f"Missing patch listed in wine-series.txt: {pname}")
            log(f"  patch [{idx}/{len(series_lines)}] {pname}")
            with pfile.open("rb") as pf:
                proc = subprocess.run(["patch", "-p1", "--batch", "--forward"], cwd=str(src_dir), stdin=pf)
                if proc.returncode != 0:
                    raise RuntimeError(f"Failed to apply patch {pname}")

        env = os.environ.copy()
        extra_bins = [str(effective_mingw_bin)]
        for bison_bin in (str(brew_prefix / "opt/bison/bin"), "/opt/homebrew/opt/bison/bin", "/usr/local/opt/bison/bin"):
            if Path(bison_bin).is_dir() and bison_bin not in extra_bins:
                extra_bins.append(bison_bin)
        extra_bins.extend([str(brew_prefix / "bin"), "/opt/homebrew/bin", "/usr/local/bin", env.get("PATH", "/usr/bin:/bin")])
        env["PATH"] = ":".join(dict.fromkeys(extra_bins))
        pkg_paths = [p for p in (str(brew_prefix / "lib/pkgconfig"), "/opt/homebrew/lib/pkgconfig", "/usr/local/lib/pkgconfig") if Path(p).is_dir()]
        if pkg_paths:
            prev_pc = env.get("PKG_CONFIG_PATH", "")
            env["PKG_CONFIG_PATH"] = ":".join(list(dict.fromkeys(pkg_paths)) + ([prev_pc] if prev_pc else []))
        if (brew_prefix / "include").is_dir():
            env["CPPFLAGS"] = f"-I{brew_prefix / 'include'} {env.get('CPPFLAGS', '')}".strip()
            env["LDFLAGS"] = f"-L{brew_prefix / 'lib'} {env.get('LDFLAGS', '')}".strip()

        log(f"[3/6] Configuring and compiling Wine {WINE_VERSION} (ARM64 + ARM64EC + WoW64, -j{args.jobs})...")
        run_step(
            [
                str(src_dir / "configure"),
                "--enable-archs=aarch64,arm64ec,i386",
                "--prefix=/usr/local",
                "--disable-tests",
                "aarch64_CC=aarch64-w64-mingw32-gcc",
                "arm64ec_CC=arm64ec-w64-mingw32-gcc",
                "i386_CC=i686-w64-mingw32-gcc",
                "x86_64_CC=x86_64-w64-mingw32-gcc",
            ],
            cwd=bld_dir,
            env=env,
        )
        run_step(["make", f"-j{args.jobs}"], cwd=bld_dir, env=env)

        lsc_out = tmp_build_root / "lsteamclient" / "aarch64-unix" / "lsteamclient.so"
        lsc_dl = work_root / "lsteamclient-dl"
        log("[4/6] Building BlacksmithWINE guest_window-aware lsteamclient.so (32-bit WoW64 Steamworks)...")
        run_step(
            [
                sys.executable,
                "-B",
                str(vineyard_root / "scripts" / "bs_build_lsteamclient.py"),
                "--wine-src", str(src_dir),
                "--wine-build", str(bld_dir),
                "--out", str(lsc_out),
                "--dl-dir", str(lsc_dl),
                "--jobs", str(args.jobs),
            ],
            env=env,
        )

        runners_dir = resolve_cfg_dir(args.app_data_dir, "wine_dir", "BLACKSMITH_WINE_DIR", "Runners")
        runners_dir.mkdir(parents=True, exist_ok=True)
        out_app = runners_dir / "BlacksmithWINE.app"
        fex_dir = args.setup_dir / "fex"

        log(f"[5/6] Packaging {out_app} with bundled MIT FEX-Emu 2611.1...")
        run_step(
            [
                sys.executable,
                str(vineyard_root / "scripts" / "package_blacksmith_wine_app.py"),
                "--wine-build", str(bld_dir),
                "--toolchain-bin", str(effective_mingw_bin),
                "--fex-dll", str(fex_dir / "libwow64fex.dll"),
                "--fex-so", str(fex_dir / "libwow64fex.so"),
                "--fex64-dll", str(fex_dir / "libarm64ecfex.dll"),
                "--fex64-so", str(fex_dir / "libarm64ecfex.so"),
                "--output", str(out_app),
            ],
            env=env,
        )

        log("[6/6] Applying Blacksmith bridge, guest_window lsteamclient.so & registering runner Shelf...")
        apply_bridge_and_shelf(args.app_data_dir, args.runtime_bin, fex_dir, out_app,
                               lsteamclient_so=lsc_out, vineyard_drv=vineyard_root / "drv")
    finally:
        shutil.rmtree(tmp_build_root, ignore_errors=True)
    log("DONE: Upstream Wine 11.23 + MIT FEX 2611.1 installed cleanly into Blacksmith.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        log(f"[FAIL] {exc}")
        sys.exit(1)
