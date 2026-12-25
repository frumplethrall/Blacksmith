#!/usr/bin/env python3
"""Package verified Wine 11.23 + FEX 2611.1 ARM64 (no-entitlement) into BlacksmithWINE.app.

Produces a self-contained macOS .app bundle matching the Blacksmith
`Contents/SharedSupport/CrossOver` runner contract:
  - Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine
  - Contents/SharedSupport/CrossOver/bin/wineserver-arm64 (-> wineserver)
  - Contents/SharedSupport/CrossOver/lib/wine/aarch64-windows/xtajit.dll (FEX WOW64 PE)
  - Contents/SharedSupport/CrossOver/lib/wine/aarch64-unix/libwow64fex.so (FEX UnixLib)
  - Contents/SharedSupport/CrossOver/lib/aarch64/*.dylib (relocated @rpath deps)
"""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
from collections import deque
from pathlib import Path

DEFAULT_WORKTREE = Path(".")
DEFAULT_WINE_BUILD = DEFAULT_WORKTREE / "build-arm64ec-noent"
DEFAULT_TOOLCHAIN_BIN = DEFAULT_WORKTREE / "toolchains/llvm-mingw-20261117-ucrt-macos-universal/bin"
DEFAULT_FEX_DLL = DEFAULT_WORKTREE / "build-fex-wow64-window/Bin/libwow64fex.dll"
DEFAULT_FEX_SO = DEFAULT_WORKTREE / "build-fex-unixlib-window/libwow64fex.so"
DEFAULT_FEX64_DLL = DEFAULT_WORKTREE / "build-fex-arm64ec-window/Bin/libarm64ecfex.dll"
DEFAULT_FEX64_SO = DEFAULT_WORKTREE / "build-fex-unixlib-window/libarm64ecfex.so"
DEFAULT_OUTPUT = Path(".")

def _detect_brew_lib_dir() -> Path:
    brew = shutil.which("brew")
    if brew:
        try:
            out = subprocess.check_output([brew, "--prefix"], text=True, stderr=subprocess.DEVNULL).strip()
            if out and (Path(out) / "lib").is_dir():
                return Path(out) / "lib"
        except Exception:
            pass
    for cand in (Path("/opt/homebrew/lib"), Path("/usr/local/lib")):
        if cand.is_dir():
            return cand
    return Path("/opt/homebrew/lib")


BREW_LIB_DIR = _detect_brew_lib_dir()

# Libraries loaded dynamically via dlopen() by Wine modules.
DLOPEN_SEED_DYLIBS = [
    ("libfreetype.6.dylib", BREW_LIB_DIR / "libfreetype.6.dylib"),
    ("libgnutls.30.dylib", BREW_LIB_DIR / "libgnutls.30.dylib"),
    ("libSDL2-2.0.0.dylib", BREW_LIB_DIR / "libSDL2-2.0.0.dylib"),
]

# Optional dlopen() bridge seeded when present (e.g. sdl2-compat -> SDL3).
OPTIONAL_DLOPEN_SEED_DYLIBS = [
    ("libSDL3.0.dylib", BREW_LIB_DIR / "libSDL3.0.dylib"),
]

EXTRA_SYMLINKS = {
    "libSDL3.dylib": "libSDL3.0.dylib",
    "libfreetype.dylib": "libfreetype.6.dylib",
    "libgnutls.dylib": "libgnutls.30.dylib",
    "libSDL2.dylib": "libSDL2-2.0.0.dylib",
}

LAUNCHER_C_SOURCE = r"""
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void setenv_default(const char *name, const char *val) {
    if (!getenv(name)) setenv(name, val, 0);
}

int main(int argc, char **argv) {
    char raw_exe[PATH_MAX];
    uint32_t size = sizeof(raw_exe);
    if (_NSGetExecutablePath(raw_exe, &size) != 0) {
        fprintf(stderr, "BlacksmithWINE: executable path too long\n");
        return 1;
    }
    char exe[PATH_MAX];
    if (!realpath(raw_exe, exe)) {
        perror("BlacksmithWINE: realpath");
        return 1;
    }
    /* exe = <App>/Contents/MacOS/BlacksmithWINE -> walk up to Contents */
    char *macos_dir = dirname(exe);
    char contents_dir[PATH_MAX];
    snprintf(contents_dir, sizeof(contents_dir), "%s/..", macos_dir);

    char cx_root[PATH_MAX];
    if (!realpath(contents_dir, cx_root)) {
        perror("BlacksmithWINE: Contents realpath");
        return 1;
    }
    char support[PATH_MAX];
    snprintf(support, sizeof(support), "%s/SharedSupport/CrossOver", cx_root);

    char loader[PATH_MAX];
    snprintf(loader, sizeof(loader),
             "%s/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine", support);

    char server[PATH_MAX];
    snprintf(server, sizeof(server), "%s/bin/wineserver-arm64", support);

    char dllpath[PATH_MAX * 3];
    snprintf(dllpath, sizeof(dllpath),
             "%s/lib/wine/aarch64-windows:%s/lib/wine/i386-windows:%s/lib/wine",
             support, support, support);

    setenv_default("WINESERVER", server);
    setenv_default("WINELOADER", loader);
    setenv_default("WINEDLLPATH", dllpath);
    setenv_default("FEX_X87REDUCEDPRECISION", "1");

    char **new_argv = calloc((size_t)argc + 1, sizeof(char *));
    if (!new_argv) return 1;
    new_argv[0] = loader;
    for (int i = 1; i < argc; i++) new_argv[i] = argv[i];
    new_argv[argc] = NULL;

    execv(loader, new_argv);
    perror("BlacksmithWINE: execv loader");
    return 127;
}
"""

BIN_WINE_WRAPPER = """#!/bin/sh
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CX_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export WINESERVER="${WINESERVER:-$CX_ROOT/bin/wineserver-arm64}"
export WINELOADER="${WINELOADER:-$CX_ROOT/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine}"
export WINEDLLPATH="${WINEDLLPATH:-$CX_ROOT/lib/wine/aarch64-windows:$CX_ROOT/lib/wine/i386-windows:$CX_ROOT/lib/wine}"
export FEX_X87REDUCEDPRECISION="${FEX_X87REDUCEDPRECISION:-1}"
exec "$WINELOADER" "$@"
"""


def run(
    cmd: list[str], *, cwd: Path | None = None, env: dict[str, str] | None = None
) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(cmd, cwd=cwd, env=env, text=True, capture_output=True)
    if res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd)}\n"
            f"stdout:\n{res.stdout[-1000:]}\nstderr:\n{res.stderr[-1000:]}"
        )
    return res


def is_macho(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with path.open("rb") as fh:
            magic = fh.read(4)
    except OSError:
        return False
    return magic in (b"\xcf\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xca\xfe\xba\xbe")


def is_system_dep(dep: str) -> bool:
    return dep.startswith("/System/") or dep.startswith("/usr/lib/")


def otool_deps(macho: Path) -> list[str]:
    out = run(["otool", "-L", str(macho)]).stdout.splitlines()
    deps: list[str] = []
    for line in out[1:]:
        line = line.strip()
        if not line:
            continue
        dep = line.split(" (compatibility version")[0].strip()
        deps.append(dep)
    return deps


def otool_rpaths(macho: Path) -> list[str]:
    out = run(["otool", "-l", str(macho)]).stdout.splitlines()
    rpaths: list[str] = []
    in_rpath = False
    for line in out:
        s = line.strip()
        if s == "cmd LC_RPATH":
            in_rpath = True
        elif in_rpath and s.startswith("path "):
            rpaths.append(s[5:].split(" (offset")[0].strip())
            in_rpath = False
    return rpaths


def resolve_dep_source(dep: str, referrer_src: Path, referrer_rpaths: list[str]) -> Path:
    if dep.startswith("/"):
        p = Path(dep)
        if p.exists():
            return p.resolve()
        raise FileNotFoundError(f"Dependency not found: {dep} (referenced by {referrer_src})")

    if dep.startswith("@loader_path/"):
        rel = dep[len("@loader_path/") :]
        cand = (referrer_src.parent / rel).resolve()
        if cand.exists():
            return cand

    if dep.startswith("@rpath/"):
        rel = dep[len("@rpath/") :]
        for rp in referrer_rpaths:
            if rp.startswith("@loader_path"):
                base = referrer_src.parent / rp[len("@loader_path") :].lstrip("/")
            else:
                base = Path(rp)
            cand = (base / rel).resolve()
            if cand.exists():
                return cand
        for fallback_dir in (BREW_LIB_DIR, Path("/opt/homebrew/lib"), Path("/usr/local/lib"), referrer_src.parent):
            cand = (fallback_dir / Path(rel).name).resolve()
            if cand.exists():
                return cand

    raise FileNotFoundError(f"Unable to resolve {dep} (referenced by {referrer_src})")


def ensure_writable(path: Path) -> None:
    mode = path.stat().st_mode
    os.chmod(path, mode | stat.S_IWUSR | stat.S_IRUSR | stat.S_IXUSR)


def clean_and_set_rpaths(macho: Path, required_rpaths: list[str]) -> None:
    ensure_writable(macho)
    current = otool_rpaths(macho)
    args: list[str] = []
    kept: list[str] = []
    for rp in current:
        if rp.startswith("/opt/homebrew") or rp.startswith("/usr/local"):
            args += ["-delete_rpath", rp]
        else:
            kept.append(rp)
    for rp in required_rpaths:
        if rp not in kept:
            args += ["-add_rpath", rp]
            kept.append(rp)
    if args:
        run(["install_name_tool", *args, str(macho)])


class BlacksmithWinePackager:
    def __init__(
        self,
        wine_build: Path,
        fex_dll: Path,
        fex_so: Path,
        fex64_dll: Path,
        fex64_so: Path,
        output_app: Path,
        toolchain_bin: Path = DEFAULT_TOOLCHAIN_BIN,
    ) -> None:
        self.wine_build = wine_build
        self.fex_dll = fex_dll
        self.fex_so = fex_so
        self.fex64_dll = fex64_dll
        self.fex64_so = fex64_so
        self.output_app = output_app
        self.toolchain_bin = toolchain_bin

    def validate_inputs(self) -> None:
        for label, path in (
            ("Wine build dir", self.wine_build),
            ("Wine loader", self.wine_build / "loader/wine.app/Contents/MacOS/wine"),
            ("wineserver", self.wine_build / "server/wineserver"),
            ("FEX WOW64 DLL", self.fex_dll),
            ("FEX WOW64 UnixLib SO", self.fex_so),
            ("FEX ARM64EC DLL", self.fex64_dll),
            ("FEX ARM64EC UnixLib SO", self.fex64_so),
        ):
            if not path.exists():
                raise FileNotFoundError(f"Missing {label}: {path}")
        for name, src in DLOPEN_SEED_DYLIBS:
            if not src.exists():
                raise FileNotFoundError(f"Missing required Homebrew dlopen dylib {name}: {src}")

    def build(self) -> None:
        self.validate_inputs()
        self.output_app.parent.mkdir(parents=True, exist_ok=True)
        staging = Path(tempfile.mkdtemp(prefix=f".{self.output_app.name}.staging.", dir=self.output_app.parent))
        try:
            app = staging / self.output_app.name
            contents = app / "Contents"
            cx = contents / "SharedSupport/CrossOver"
            cx.mkdir(parents=True)

            self._install_wine(cx)
            self._install_fex(cx)
            self._install_wrappers(cx)
            self._bundle_and_relocate_dylibs(cx)
            self._create_outer_app_metadata(contents)
            self._codesign_all(app, cx)

            backup: Path | None = None
            if self.output_app.exists():
                backup = staging / f"{self.output_app.name}.old"
                self.output_app.rename(backup)
            app.rename(self.output_app)
            if backup and backup.exists():
                shutil.rmtree(backup)
        finally:
            shutil.rmtree(staging, ignore_errors=True)

    def _install_wine(self, cx: Path) -> None:
        print("[1/6] Installing Wine 11.23 runtime (make install-lib)...")
        make_env = os.environ.copy()
        if self.toolchain_bin.is_dir():
            make_env["PATH"] = f"{self.toolchain_bin}:{make_env.get('PATH', '')}"
        with tempfile.TemporaryDirectory(prefix="wine_destdir_") as destdir:
            run(["make", "-j8", "install-lib", f"DESTDIR={destdir}"], cwd=self.wine_build, env=make_env)
            installed_root = Path(destdir) / "usr/local"
            if not installed_root.exists():
                raise RuntimeError(f"Expected {installed_root} after make install-lib")
            for sub in ("bin", "lib", "share"):
                src = installed_root / sub
                if src.exists():
                    shutil.copytree(src, cx / sub, symlinks=True)

    def _install_fex(self, cx: Path) -> None:
        print("[2/6] Installing FEX 2611.1 (32-bit xtajit.dll + 64-bit xtajit64.dll + unixlibs)...")
        win64_dir = cx / "lib/wine/aarch64-windows"
        unix_dir = cx / "lib/wine/aarch64-unix"
        win64_dir.mkdir(parents=True, exist_ok=True)
        unix_dir.mkdir(parents=True, exist_ok=True)

        # Wine's wine.inf registers Wow64\x86 = "xtajit.dll" and Wow64\amd64 = "xtajit64.dll".
        # FEX PE modules request unixlibs "libwow64fex" / "libarm64ecfex" regardless of DLL name.
        for dst, src in (
            (win64_dir / "xtajit.dll", self.fex_dll),
            (win64_dir / "libwow64fex.dll", self.fex_dll),
            (win64_dir / "xtajit64.dll", self.fex64_dll),
            (win64_dir / "libarm64ecfex.dll", self.fex64_dll),
        ):
            shutil.copy2(src, dst)
            os.chmod(dst, 0o644)

        for dst, src in (
            (unix_dir / "libwow64fex.so", self.fex_so),
            (unix_dir / "libarm64ecfex.so", self.fex64_so),
        ):
            shutil.copy2(src, dst)
            os.chmod(dst, 0o755)

    def _install_wrappers(self, cx: Path) -> None:
        print("[3/6] Wiring bin/wineserver-arm64 and bin/wine drop-in entrypoints...")
        bin_dir = cx / "bin"
        bin_dir.mkdir(parents=True, exist_ok=True)

        server = bin_dir / "wineserver"
        if not server.exists():
            shutil.copy2(self.wine_build / "server/wineserver", server)
            os.chmod(server, 0o755)

        server_arm64 = bin_dir / "wineserver-arm64"
        if server_arm64.exists() or server_arm64.is_symlink():
            server_arm64.unlink()
        server_arm64.symlink_to("wineserver")

        wine_bin = bin_dir / "wine"
        if wine_bin.exists() or wine_bin.is_symlink():
            wine_bin.unlink()
        wine_bin.write_text(BIN_WINE_WRAPPER)
        os.chmod(wine_bin, 0o755)

    def _bundle_and_relocate_dylibs(self, cx: Path) -> None:
        print("[4/6] Collecting & relocating non-system Homebrew dylibs into lib/aarch64/...")
        lib_aarch64 = cx / "lib/aarch64"
        lib_aarch64.mkdir(parents=True, exist_ok=True)

        unix_dir = cx / "lib/wine/aarch64-unix"
        wine_loader = unix_dir / "wine.app/Contents/MacOS/wine"
        unix_sos = sorted(p for p in unix_dir.glob("*.so") if is_macho(p))

        # Map bundled soname -> original resolved source path on host
        bundled: dict[str, Path] = {}
        queue: deque[tuple[str, Path]] = deque()

        def enqueue(soname: str, resolved_src: Path) -> None:
            if soname not in bundled:
                bundled[soname] = resolved_src
                queue.append((soname, resolved_src))

        # 1. Seed dlopen() dylibs (plus optional sdl2-compat SDL3 bridge when installed)
        for soname, src in DLOPEN_SEED_DYLIBS:
            enqueue(soname, src.resolve())
        for soname, src in OPTIONAL_DLOPEN_SEED_DYLIBS:
            if src.exists():
                enqueue(soname, src.resolve())

        # 2. Scan Wine unixlibs and bin Mach-O executables for direct non-system dependencies
        scan_targets: list[Path] = [*unix_sos, wine_loader]
        for p in (cx / "bin").iterdir():
            if is_macho(p):
                scan_targets.append(p)

        for target in scan_targets:
            rpaths = otool_rpaths(target)
            for dep in otool_deps(target):
                if is_system_dep(dep):
                    continue
                if dep.startswith("@rpath/") and Path(dep).name == target.name:
                    continue
                # Skip Wine-internal unixlib references (e.g. @rpath/ntdll.so or ntdll.so)
                dep_name = Path(dep).name
                if (unix_dir / dep_name).exists():
                    continue
                src = resolve_dep_source(dep, target, rpaths)
                enqueue(dep_name, src)

        # 3. Transitively resolve all dependencies of bundled dylibs
        while queue:
            soname, src_path = queue.popleft()
            dst_path = lib_aarch64 / soname
            if not dst_path.exists():
                shutil.copy2(src_path, dst_path)
                ensure_writable(dst_path)

            src_rpaths = otool_rpaths(src_path)
            for dep in otool_deps(src_path):
                if is_system_dep(dep):
                    continue
                dep_name = Path(dep).name
                if dep_name == soname:
                    continue
                dep_src = resolve_dep_source(dep, src_path, src_rpaths)
                enqueue(dep_name, dep_src)

        # 4. Create convenience unversioned symlinks (including libSDL3.dylib for sdl2-compat)
        for link_name, target_name in EXTRA_SYMLINKS.items():
            if (lib_aarch64 / target_name).exists():
                link_path = lib_aarch64 / link_name
                if link_path.exists() or link_path.is_symlink():
                    link_path.unlink()
                link_path.symlink_to(target_name)

        # 5. Rewrite install names & rpaths on all bundled dylibs
        for soname in sorted(bundled):
            dylib = lib_aarch64 / soname
            ensure_writable(dylib)
            args = ["-id", f"@rpath/{soname}"]
            for dep in otool_deps(dylib):
                if is_system_dep(dep):
                    continue
                dep_name = Path(dep).name
                if dep_name == soname:
                    continue
                new_dep = f"@rpath/{dep_name}"
                if dep != new_dep:
                    args += ["-change", dep, new_dep]
            run(["install_name_tool", *args, str(dylib)])
            clean_and_set_rpaths(dylib, ["@loader_path"])

        # 6. Rewrite install names & rpaths on Wine unixlibs and wine.app loader.
        # Note: Mach-O header pad in pre-linked Wine binaries is ~40-64 bytes, so we only
        # add the single 40-byte rpath on modules that link or dlopen bundled libs, and the
        # single 48-byte rpath on wine.app/Contents/MacOS/wine (which dyld inherits across
        # all loaded unixlibs).
        dlopen_unixlibs = {"win32u.so", "dwrite.so", "crypt32.so", "secur32.so", "winebus.so"}
        for so in unix_sos:
            ensure_writable(so)
            args = []
            for dep in otool_deps(so):
                if is_system_dep(dep):
                    continue
                dep_name = Path(dep).name
                if dep_name == so.name or (unix_dir / dep_name).exists():
                    continue
                new_dep = f"@rpath/{dep_name}"
                if dep != new_dep:
                    args += ["-change", dep, new_dep]
            if args:
                run(["install_name_tool", *args, str(so)])
            if args or so.name in dlopen_unixlibs:
                clean_and_set_rpaths(so, ["@loader_path/../../aarch64"])

        clean_and_set_rpaths(wine_loader, ["@loader_path/../../../../../aarch64"])

        print(f"    Bundled {len(bundled)} dylibs into lib/aarch64/ and relocated {len(unix_sos)} Wine unixlibs.")

    def _create_outer_app_metadata(self, contents: Path) -> None:
        print("[5/6] Building BlacksmithWINE.app metadata and native arm64 launcher...")
        macos_dir = contents / "MacOS"
        macos_dir.mkdir(parents=True, exist_ok=True)
        launcher_bin = macos_dir / "BlacksmithWINE"

        with tempfile.TemporaryDirectory(prefix="bswine_launcher_") as tmp:
            src_c = Path(tmp) / "launcher.c"
            src_c.write_text(LAUNCHER_C_SOURCE)
            run(["/usr/bin/clang", "-arch", "arm64", "-O2", "-Wall", "-Wextra", str(src_c), "-o", str(launcher_bin)])
        os.chmod(launcher_bin, 0o755)

        (contents / "PkgInfo").write_text("APPL????")
        plist = {
            "CFBundleAllowMixedLocalizations": True,
            "CFBundleDevelopmentRegion": "English",
            "CFBundleExecutable": "BlacksmithWINE",
            "CFBundleIdentifier": "com.blacksmith.wine",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "BlacksmithWINE",
            "CFBundleDisplayName": "BlacksmithWINE",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "11.23",
            "CFBundleSignature": "????",
            "CFBundleVersion": "11.23-fex2611.1-arm64ec-noent",
            "LSMinimumSystemVersion": "14.0",
            "NSHighResolutionCapable": True,
        }
        with (contents / "Info.plist").open("wb") as fh:
            plistlib.dump(plist, fh)

    def _codesign_all(self, app: Path, cx: Path) -> None:
        print("[6/6] Ad-hoc signing binaries and bundles (0 restricted Apple entitlements)...")
        lib_aarch64 = cx / "lib/aarch64"
        unix_dir = cx / "lib/wine/aarch64-unix"
        inner_wine_app = unix_dir / "wine.app"

        # Sign dylibs and unixlibs first
        to_sign: list[Path] = []
        to_sign.extend(p for p in sorted(lib_aarch64.iterdir()) if is_macho(p))
        to_sign.extend(p for p in sorted(unix_dir.glob("*.so")) if is_macho(p))
        to_sign.extend(p for p in sorted((cx / "bin").iterdir()) if is_macho(p))
        for item in to_sign:
            run(["codesign", "--force", "--sign", "-", str(item)])

        # Sign nested wine.app (plain ad-hoc, NO cross-architecture-support entitlement)
        run(["codesign", "--force", "--sign", "-", str(inner_wine_app)])

        # Sign outer BlacksmithWINE.app
        run(["codesign", "--force", "--sign", "-", str(app)])


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--wine-build", type=Path, default=DEFAULT_WINE_BUILD)
    p.add_argument("--toolchain-bin", type=Path, default=DEFAULT_TOOLCHAIN_BIN)
    p.add_argument("--fex-dll", type=Path, default=DEFAULT_FEX_DLL)
    p.add_argument("--fex-so", type=Path, default=DEFAULT_FEX_SO)
    p.add_argument("--fex64-dll", type=Path, default=DEFAULT_FEX64_DLL)
    p.add_argument("--fex64-so", type=Path, default=DEFAULT_FEX64_SO)
    p.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    return p.parse_args()


def main() -> None:
    args = parse_args()
    packager = BlacksmithWinePackager(
        wine_build=args.wine_build,
        fex_dll=args.fex_dll,
        fex_so=args.fex_so,
        fex64_dll=args.fex64_dll,
        fex64_so=args.fex64_so,
        output_app=args.output,
        toolchain_bin=args.toolchain_bin,
    )
    packager.build()
    print(f"DONE: Built {args.output}")


if __name__ == "__main__":
    main()
