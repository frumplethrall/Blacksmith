#!/usr/bin/env python3
"""On-demand BlacksmithWINE guest_window-aware aarch64-unix/lsteamclient.so builder.

Fetches Valve's pinned Proton lsteamclient sources and NotProton's pinned macOS
overlay on demand (SHA-256 verified), applies Blacksmith's guest_window WoW64
pointer translation patches, compiles & links against Wine 11.23's ntdll.so,
and mechanically verifies ___wine_guest_ptr linkage before installation.
"""
from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

from bs_lsteamclient_patches import (
    GUEST_WINDOW_PATCHES,
    NOTPROTON_COMMIT,
    NOTPROTON_FILES,
    PROTON_COMMIT,
    PROTON_DIGEST,
    apply_guest_window_patches,
)


def log(msg: str) -> None:
    print(msg, flush=True)


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest().lower()


def tree_sha256(root: Path) -> str:
    h = hashlib.sha256()
    for p in sorted(q for q in root.rglob("*") if q.is_file()):
        h.update(hashlib.sha256(str(p.relative_to(root)).encode()).digest())
        h.update(hashlib.sha256(p.read_bytes()).digest())
    return h.hexdigest().lower()


def download_file(url: str, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    part = dst.with_name(dst.name + ".part")
    proc = subprocess.run(["/usr/bin/curl", "-fsSL", "-o", str(part), url])
    if proc.returncode != 0:
        part.unlink(missing_ok=True)
        raise RuntimeError(f"Download failed (exit {proc.returncode}): {url}")
    part.replace(dst)


def fetch_proton_lsteamclient(dl_dir: Path) -> Path:
    proton_base = dl_dir / f"proton-{PROTON_COMMIT}"
    if not proton_base.is_dir():
        tarball = dl_dir / f"proton-{PROTON_COMMIT}.tar.gz"
        if not tarball.is_file():
            log(f"  Fetching Valve Proton {PROTON_COMMIT[:12]} lsteamclient...")
            download_file(f"https://codeload.github.com/ValveSoftware/Proton/tar.gz/{PROTON_COMMIT}", tarball)
        part = dl_dir / f"proton-{PROTON_COMMIT}.part"
        if part.exists():
            shutil.rmtree(part)
        part.mkdir(parents=True)
        subprocess.run(
            ["/usr/bin/tar", "xzf", str(tarball), "-C", str(part), "--strip-components=2", "*/lsteamclient/"],
            check=True,
        )
        part.replace(proton_base)
    got = tree_sha256(proton_base)
    if got != PROTON_DIGEST:
        raise RuntimeError(f"Proton lsteamclient digest mismatch (got {got}, want {PROTON_DIGEST})")
    return proton_base


def fetch_notproton_overlay(dl_dir: Path) -> Path:
    np_dir = dl_dir / f"notproton-{NOTPROTON_COMMIT}"
    for rel, want_sha in NOTPROTON_FILES:
        dst = np_dir / rel
        if not dst.is_file() or file_sha256(dst) != want_sha:
            url = f"https://raw.githubusercontent.com/NotProtonNot/NotProton/{NOTPROTON_COMMIT}/lsteamclient/{rel}"
            download_file(url, dst)
            got = file_sha256(dst)
            if got != want_sha:
                dst.unlink(missing_ok=True)
                raise RuntimeError(f"NotProton {rel} SHA-256 mismatch (got {got}, want {want_sha})")
    return np_dir


def assemble_patched_source(proton_base: Path, np_dir: Path, src_dir: Path) -> None:
    if src_dir.exists():
        shutil.rmtree(src_dir)
    shutil.copytree(proton_base, src_dir)
    for fn in ("steamclient_main.c", "unix_steam_input_manual.cpp", "unixlib.cpp"):
        shutil.copy2(np_dir / fn, src_dir / fn)
    sdk_165x = src_dir / "steamworks_sdk_165x"
    sdk_165x.mkdir(parents=True, exist_ok=True)
    for fn in ("steamtypes.h", "steamclientpublic.h", "steamnetworkingtypes.h", "steamuniverse.h"):
        shutil.copy2(src_dir / "steamworks_sdk_165" / fn, sdk_165x / fn)
    shutil.copy2(np_dir / "steamworks_sdk_165x" / "isteamnetworkingsocketsserialized.h", sdk_165x)
    with (np_dir / "serialized005.patch").open("rb") as pf:
        subprocess.run(["/usr/bin/patch", "-p1", "--batch", "--forward", "-s"], cwd=str(src_dir), stdin=pf, check=True)
    apply_guest_window_patches(src_dir)


def parse_makefile_cpp_list(makefile_in: Path) -> list[str]:
    pat = re.compile(r"^\s*([A-Za-z0-9_]+\.cpp)\s*\\*\s*$")
    return [m.group(1) for ln in makefile_in.read_text(encoding="utf-8").splitlines() if (m := pat.match(ln))]


def _cmd_out(cmd: list[str]) -> str:
    res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    return res.stdout + res.stderr


def verify_lsteamclient_so(so: Path) -> None:
    if not so.is_file():
        raise RuntimeError(f"Missing built lsteamclient.so: {so}")
    arch = _cmd_out(["/usr/bin/lipo", "-archs", str(so)]).strip()
    if arch != "arm64":
        raise RuntimeError(f"Expected arm64 lsteamclient.so, got {arch}")
    if so.stat().st_size <= 1_000_000:
        raise RuntimeError(f"lsteamclient.so unexpectedly small ({so.stat().st_size} bytes)")
    if "linker-signed" not in _cmd_out(["/usr/bin/codesign", "-dv", str(so)]):
        raise RuntimeError("lsteamclient.so is not linker-signed")
    undef = _cmd_out(["/usr/bin/nm", "-u", str(so)])
    for sym in ("___wine_guest_ptr", "___wine_guest_u64_ptr"):
        if sym not in undef:
            raise RuntimeError(f"lsteamclient.so missing required import {sym}")
    dis = _cmd_out(["/usr/bin/otool", "-tV", str(so)]).splitlines()
    in_fn, found_call = False, False
    for ln in dis:
        if ln.startswith("_wow64_steamclient_init:"):
            in_fn = True
        elif in_fn and re.match(r"^_[A-Za-z0-9_]+:", ln):
            break
        elif in_fn and "___wine_guest_ptr" in ln:
            found_call = True
            break
    if not found_call:
        raise RuntimeError("_wow64_steamclient_init does not call ___wine_guest_ptr")


def build_lsteamclient(wine_src: Path, wine_build: Path, out_so: Path,
                       dl_dir: Path, jobs: int, min_ver: str = "15.0") -> Path:
    ntdll_so = wine_build / "dlls" / "ntdll" / "ntdll.so"
    for req in (wine_src / "include" / "wine" / "guest_window.h", wine_build / "include" / "config.h", ntdll_so):
        if not req.is_file():
            raise RuntimeError(f"Missing Wine build prerequisite for lsteamclient.so: {req}")
    if "___wine_guest_ptr" not in _cmd_out(["/usr/bin/nm", "-gU", str(ntdll_so)]):
        raise RuntimeError(f"{ntdll_so} does not export ___wine_guest_ptr")
    proton_base = fetch_proton_lsteamclient(dl_dir)
    np_dir = fetch_notproton_overlay(dl_dir)
    work = out_so.parent / ".lsteamclient_work"
    src_dir, obj_dir = work / "src", work / "obj"
    try:
        assemble_patched_source(proton_base, np_dir, src_dir)
        obj_dir.mkdir(parents=True, exist_ok=True)
        cpps = parse_makefile_cpp_list(src_dir / "Makefile.in")
        if not cpps:
            raise RuntimeError("No .cpp units found in lsteamclient Makefile.in")
        log(f"  Compiling {len(cpps)} guest_window-aware lsteamclient units (-j{jobs})...")
        base_flags = [
            "/usr/bin/clang++", "-arch", "arm64", f"-mmacosx-version-min={min_ver}",
            "-Werror=unguarded-availability-new", "-Wno-macro-redefined",
            "-Wno-deprecated-declarations", "-Wno-format",
            f"-I{src_dir}", f"-I{wine_build / 'include'}", f"-I{wine_src / 'include'}",
            "-D__WINESRC__", "-DSTEAM_API_EXPORTS", "-Dprivate=public", "-Dprotected=public",
            "-DWINE_UNIX_LIB", "-fPIC", "-fasynchronous-unwind-tables", "-g", "-O2",
        ]
        def _compile(cpp: str) -> Path:
            obj = obj_dir / (Path(cpp).stem + ".o")
            subprocess.run([*base_flags, "-c", str(src_dir / cpp), "-o", str(obj)], check=True)
            return obj
        with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
            objs = list(pool.map(_compile, cpps))
        out_so.parent.mkdir(parents=True, exist_ok=True)
        part = out_so.with_name(out_so.name + ".part")
        subprocess.run([
            "/usr/bin/clang", "-arch", "arm64", f"-mmacosx-version-min={min_ver}", "-dynamiclib",
            "-install_name", "@rpath/lsteamclient.so", "-Wl,-rpath,@loader_path/",
            *(str(o) for o in objs), str(ntdll_so), "-lc++", "-Wl,-undefined,dynamic_lookup",
            "-o", str(part),
        ], check=True)
        verify_lsteamclient_so(part)
        part.replace(out_so)
        log(f"[OK] Built & verified guest_window lsteamclient.so ({out_so.stat().st_size} bytes)")
        return out_so
    finally:
        shutil.rmtree(work, ignore_errors=True)


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="bs-lsc-selftest-") as td:
        root = Path(td)
        mk = root / "Makefile.in"
        mk.write_text("SOURCES = \\\n\tunixlib.cpp \\\n\tsteamclient_main.c \\\n\tunix_foo.cpp\n", encoding="utf-8")
        assert parse_makefile_cpp_list(mk) == ["unixlib.cpp", "unix_foo.cpp"]

        src = root / "src"
        src.mkdir()
        by_file: dict[str, list[str]] = {}
        for rel, old, _new, cnt in GUEST_WINDOW_PATCHES:
            by_file.setdefault(rel, []).append((old + "\n") * cnt)
        for rel, chunks in by_file.items():
            (src / rel).write_text("\n".join(chunks), encoding="utf-8")
        d0 = tree_sha256(src)
        assert d0 == tree_sha256(src)
        apply_guest_window_patches(src)
        assert tree_sha256(src) != d0
        assert "__wine_guest_ptr" in (src / "steamclient_structs.h").read_text(encoding="utf-8")
        assert "__wine_guest_u64_ptr" in (src / "unix_steam_matchmaking_manual.cpp").read_text(encoding="utf-8")

        failed_closed = False
        try:
            apply_guest_window_patches(src)
        except RuntimeError:
            failed_closed = True
        assert failed_closed, "re-applying guest_window patches did not fail closed"
    log("[PASS] bs_build_lsteamclient self-test verified (Makefile parse, 6 fail-closed patches, tree digest)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--wine-src", type=Path, default=None)
    ap.add_argument("--wine-build", type=Path, default=None)
    ap.add_argument("--out", type=Path, default=None)
    ap.add_argument("--dl-dir", type=Path, default=None)
    ap.add_argument("--jobs", type=int, default=max(2, os.cpu_count() or 4))
    ap.add_argument("--min-ver", default="15.0")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        return run_self_test()
    if not (args.wine_src and args.wine_build and args.out and args.dl_dir):
        raise RuntimeError("--wine-src, --wine-build, --out, and --dl-dir are required")
    build_lsteamclient(args.wine_src, args.wine_build, args.out, args.dl_dir, args.jobs, args.min_ver)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        log(f"[FAIL] {exc}")
        sys.exit(1)
