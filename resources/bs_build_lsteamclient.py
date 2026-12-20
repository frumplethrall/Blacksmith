#!/usr/bin/env python3
"""On-demand BlacksmithWINE guest_window-aware aarch64-unix/lsteamclient.so builder.

Fetches Valve's pinned Proton lsteamclient sources and NotProton's pinned macOS
overlay on demand (SHA-256 verified), applies Blacksmith's guest_window WoW64
pointer translation patches, compiles & links against Wine 11.23's ntdll.so,
and mechanically verifies ___wine_guest_ptr linkage before installation.
"""
from __future__ import annotations

import hashlib
import shutil
import subprocess
from pathlib import Path

from bs_lsteamclient_patches import (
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
