#!/usr/bin/env python3
"""
Blacksmith Official Masterlist & Release Update Engine (`bs_masterlist.py`).

Single source of truth for:
  1. Checking `masterlist.json` + live per-release `blacksmith-source.json`
     manifests across Blacksmith Core Runtime, Dev SDK, Patrons, Shelves,
     Casts, and Blacksmith.app.
  2. Validating third-party GitHub repositories (`owner/repo` or URL) against
     `blacksmith.source.v1` before allowing 1-click installs.
  3. Downloading, SHA-256 verifying, codesign verifying, and atomically
     installing Runtime, SDK, Patrons, Shelves, and Casts into App Support.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

VER4_RE = re.compile(r"^\d+\.\d+\.\d+\.\d+$")
VER_FLEX_RE = re.compile(r"^\d+(?:\.\d+){0,3}$")
SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
ID_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")

TAB_ALERT_OVERVIEW = 1 << 0
TAB_ALERT_PATRONS = 1 << 1
TAB_ALERT_RUNTIMES = 1 << 2
TAB_ALERT_SHELVES = 1 << 3
TAB_ALERT_STORES = 1 << 4
TAB_ALERT_DEVELOPER = 1 << 5

DEFAULT_ABI_GEN = 4
USER_AGENT = "BlacksmithApp-Updater/1.0"


def sanitize_tsv(val: object) -> str:
    s = str(val if val is not None else "")
    return s.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip()


def parse_ver_tuple(ver: str) -> tuple[int, int, int, int] | None:
    v = (ver or "").strip()
    if not VER_FLEX_RE.match(v):
        return None
    parts = [int(p) for p in v.split(".")]
    while len(parts) < 4:
        parts.append(0)
    return (parts[0], parts[1], parts[2], parts[3])


def version_is_newer(remote_ver: str, local_ver: str) -> bool:
    rt = parse_ver_tuple(remote_ver)
    if rt is None:
        return False
    lt = parse_ver_tuple(local_ver)
    if lt is None:
        return True
    return rt > lt


def is_abi_compatible(
    kind: str, abi_gen: int, min_sdk_ver: str, local_core_ver: str, host_abi_gen: int
) -> bool:
    if kind not in ("patron", "cast"):
        return True
    if abi_gen != host_abi_gen:
        return False
    if local_core_ver:
        ct = parse_ver_tuple(local_core_ver)
        mt = parse_ver_tuple(min_sdk_ver)
        if ct and mt:
            if (ct[0], ct[1]) != (mt[0], mt[1]):
                return False
            if ct < mt:
                return False
    return True


def normalize_github_repo(raw: str) -> str | None:
    s = (raw or "").strip()
    if not s:
        return None
    if s.startswith(("https://github.com/", "http://github.com/")):
        parsed = urllib.parse.urlparse(s)
        parts = [p for p in parsed.path.split("/") if p]
        if len(parts) < 2:
            return None
        owner, repo = parts[0], parts[1]
    elif "/" in s and "://" not in s:
        parts = [p for p in s.split("/") if p]
        if len(parts) != 2:
            return None
        owner, repo = parts[0], parts[1]
    else:
        return None
    if repo.endswith(".git"):
        repo = repo[:-4]
    cand = f"{owner}/{repo}"
    return cand if REPO_RE.match(cand) else None


def parse_kv_conf(path: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    if not path.is_file():
        return out
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.split("#", 1)[0].strip()
        if not line or "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.strip()
    return out


def fetch_json(url: str, timeout: float = 8.0) -> dict | None:
    if not url or not url.startswith("https://"):
        return None
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            if resp.status != 200:
                return None
            return json.loads(resp.read().decode("utf-8"))
    except Exception:
        return None


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest().lower()


def validate_source_manifest(data: object, require_sha: bool = True) -> list[str]:
    errs: list[str] = []
    if not isinstance(data, dict):
        return ["manifest root must be JSON object"]
    if data.get("schema") != "blacksmith.source.v1":
        errs.append(f"invalid schema {data.get('schema')!r}")
    kind = data.get("kind")
    if kind not in ("core", "sdk", "app", "patron", "shelf", "shelf_catalog"):
        errs.append(f"invalid kind {kind!r}")
    if not isinstance(data.get("repo"), str) or not REPO_RE.match(str(data.get("repo"))):
        errs.append(f"invalid repo {data.get('repo')!r}")
    ver = str(data.get("version") or "")
    if not VER_FLEX_RE.match(ver):
        errs.append(f"invalid version {ver!r}")

    def check_assets(assets: object, label: str) -> None:
        if not isinstance(assets, list) or not assets:
            errs.append(f"{label}: missing assets")
            return
        for a in assets:
            if not isinstance(a, dict):
                errs.append(f"{label}: asset not an object")
                continue
            u = str(a.get("url") or "")
            if not u.startswith(("https://", "file://")):
                errs.append(f"{label}: non-HTTPS asset URL {u!r}")
            sha = str(a.get("sha256") or "")
            sz = a.get("bytes", 0)
            if require_sha:
                if not SHA256_RE.match(sha):
                    errs.append(f"{label}: missing/invalid 64-hex sha256")
                if not isinstance(sz, int) or sz <= 0:
                    errs.append(f"{label}: invalid byte size {sz!r}")

    if kind == "shelf_catalog":
        items = data.get("items")
        if not isinstance(items, list) or not items:
            errs.append("shelf_catalog missing items[]")
        else:
            for it in items:
                check_assets(it.get("assets"), f"item:{it.get('id')}")
    else:
        check_assets(data.get("assets"), str(kind))
    return errs


def resolve_config_dirs(app_data: Path) -> dict[str, Path]:
    specs = (
        ("forge", "forge_dir", ("BLACKSMITH_FORGE_DIR", "BLACKSMITH_RUNTIME_DIR"), "Runtime"),
        ("sdk", "sdk_dir", ("BLACKSMITH_SDK_DIR",), "SDK"),
        ("patrons", "patrons_dir", ("BLACKSMITH_PATRONS_DIR",), "Patrons"),
        ("shelves", "shelves_dir", ("BLACKSMITH_SHELVES_DIR",), "Shelves"),
        ("casts", "casts_dir", ("BLACKSMITH_CASTS_DIR",), "Casts"),
        ("cache", "cache_dir", ("BLACKSMITH_CACHE_DIR",), "Cache"),
    )
    kv = parse_kv_conf(app_data / "Config" / "blacksmith.conf")
    def_root = (Path.home() / "Library" / "Application Support" / "Blacksmith").resolve()
    env_root = os.environ.get("BLACKSMITH_DIR") or os.environ.get("BLACKSMITH_APP_DATA_DIR") or ""
    use_env = (app_data.expanduser().resolve() == def_root) or (
        bool(env_root) and Path(env_root).expanduser().resolve() == app_data.expanduser().resolve()
    )
    out: dict[str, Path] = {}
    for key, conf_k, env_ks, sub in specs:
        val = kv.get(conf_k, "")
        if use_env:
            for ek in env_ks:
                if os.environ.get(ek):
                    val = os.environ[ek]
                    break
        out[key] = Path(val).expanduser() if val else (app_data / sub)
    return out


def detect_local_state(app_data: Path) -> dict:
    dirs = resolve_config_dirs(app_data)
    state: dict = {
        "core_ver": "",
        "sdk_ver": "",
        "patrons": {},
        "shelves": {},
        "casts": {},
    }

    # Core Runtime in Universal Config Forge dir
    rt_dir = dirs["forge"]
    rt_ver_file = rt_dir / "VERSION"
    if (rt_dir / "bin" / "blacksmith.bsmith").is_file() and (
        rt_dir / "bin" / "bs_shopkeep_runner"
    ).is_file():
        if rt_ver_file.is_file():
            state["core_ver"] = rt_ver_file.read_text(encoding="utf-8").strip()
        else:
            state["core_ver"] = "0.4.0.0"

    # Optional Dev SDK in Universal Config SDK dir
    sdk_cand = dirs["sdk"]
    if (sdk_cand / "share" / "blacksmith-sdk.mk").is_file():
        vf = sdk_cand / "VERSION"
        if vf.is_file():
            state["sdk_ver"] = vf.read_text(encoding="utf-8").strip()
        else:
            vh = sdk_cand / "include" / "bs_abi_version.h"
            if vh.is_file():
                m = re.search(
                    r'^\s*#define\s+BS_VER_STRING\s+"([^"]+)"',
                    vh.read_text(encoding="utf-8", errors="replace"),
                    re.M,
                )
                if m:
                    state["sdk_ver"] = m.group(1)

    # Patrons in Universal Config Patrons dir
    pdir = dirs["patrons"]
    if pdir.is_dir():
        for entry in sorted(pdir.iterdir()):
            if entry.is_dir() and entry.name.endswith(".patron"):
                mc = parse_kv_conf(entry / "Contents" / "Resources" / "manifest.conf")
                stem = mc.get("stem") or entry.name[:-7]
                ver = mc.get("version") or "0.0.0.0"
                state["patrons"][stem] = ver

    # Shelves in Universal Config Shelves dir
    sdir = dirs["shelves"]
    if sdir.is_dir():
        for entry in sorted(sdir.iterdir()):
            sc = entry / "shelf.conf"
            if entry.is_dir() and sc.is_file():
                kv = parse_kv_conf(sc)
                sid = kv.get("id") or entry.name
                state["shelves"][sid] = kv.get("version") or "0.0.0.0"

    # Casts in Universal Config Casts dir
    cdir = dirs["casts"]
    if cdir.is_dir():
        for entry in sorted(cdir.iterdir()):
            if entry.is_file() and entry.name.endswith(".bsmith"):
                cid = entry.name[:-7]
                vf = cdir / f".{cid}.version"
                if vf.is_file():
                    state["casts"][cid] = vf.read_text(encoding="utf-8").strip()
                else:
                    state["casts"][cid] = state["core_ver"] or "0.4.0.0"

    return state


def load_masterlist(bundled_path: Path, url_override: str | None, offline: bool) -> tuple[dict, bool, str]:
    bundled = json.loads(bundled_path.read_text(encoding="utf-8"))
    if offline:
        return bundled, True, ""
    url = url_override or str(bundled.get("masterlist_url") or "")
    live = fetch_json(url, timeout=6.0)
    if live and live.get("schema") == "blacksmith.masterlist.v1":
        return live, True, ""
    # Fallback cleanly to bundled masterlist (e.g. offline or before first App repo push)
    return bundled, False, "Using bundled catalog (live masterlist unavailable)"


def cmd_check(args: argparse.Namespace) -> int:
    app_data = Path(args.app_data)
    bundled_ml = Path(args.bundled_masterlist)
    if not bundled_ml.is_file():
        print(f"SUMMARY\t0\t0\t0\t\tMissing bundled masterlist: {bundled_ml}")
        return 1

    ml, live_ml_ok, warn_msg = load_masterlist(bundled_ml, args.masterlist_url, args.offline)
    local = detect_local_state(app_data)
    host_abi = int(args.host_abi_gen or DEFAULT_ABI_GEN)

    # Collect unique release manifest URLs to fetch in parallel
    rel_urls: set[str] = set()
    for sec in ("app", "core", "sdk"):
        obj = ml.get(sec)
        if isinstance(obj, dict) and obj.get("release_manifest_url"):
            rel_urls.add(str(obj["release_manifest_url"]))
    for lst in ("patrons", "shelves", "casts"):
        for ent in ml.get(lst, []):
            if isinstance(ent, dict) and ent.get("release_manifest_url"):
                rel_urls.add(str(ent["release_manifest_url"]))

    manifests: dict[str, dict] = {}
    if not args.offline and rel_urls:
        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
            futs = {ex.submit(fetch_json, u, 8.0): u for u in sorted(rel_urls)}
            for fut, u in futs.items():
                res = fut.result()
                if res and not validate_source_manifest(res, require_sha=True):
                    manifests[u] = res

    def pick_asset(m: dict | None, role: str, item_id: str = "") -> dict | None:
        if not m:
            return None
        if m.get("kind") == "shelf_catalog":
            for it in m.get("items", []):
                if it.get("id") == item_id:
                    assets = it.get("assets") or []
                    return assets[0] if assets else None
            return None
        for a in m.get("assets", []):
            if item_id and a.get("id") == item_id:
                return a
            if a.get("role") == role:
                return a
        return (m.get("assets") or [None])[0]

    items: list[dict] = []
    tab_alerts = 0
    total_updates = 0

    def add_item(
        kind: str,
        item_id: str,
        name: str,
        category: str,
        repo: str,
        desc: str,
        inst_ver: str,
        rem_ver: str,
        min_sdk: str,
        abi_gen: int,
        recommended: bool,
        asset_url: str,
    ) -> None:
        nonlocal tab_alerts, total_updates
        installed = bool(inst_ver)
        compat = is_abi_compatible(kind, abi_gen, min_sdk, local["core_ver"], host_abi)
        upd = installed and version_is_newer(rem_ver, inst_ver) and compat
        if upd:
            total_updates += 1
        if kind == "app" and upd:
            tab_alerts |= TAB_ALERT_OVERVIEW
        elif kind == "core" and (upd or not installed):
            tab_alerts |= TAB_ALERT_OVERVIEW | TAB_ALERT_RUNTIMES
        elif kind == "sdk" and upd:
            tab_alerts |= TAB_ALERT_DEVELOPER
        elif kind == "patron" and upd:
            tab_alerts |= TAB_ALERT_PATRONS
        elif kind == "shelf" and upd:
            tab_alerts |= TAB_ALERT_SHELVES
        elif kind == "cast" and upd:
            tab_alerts |= TAB_ALERT_SHELVES
        items.append(
            {
                "kind": kind,
                "id": item_id,
                "name": name,
                "category": category,
                "repo": repo,
                "description": desc,
                "installed_ver": inst_ver,
                "remote_ver": rem_ver,
                "min_sdk_ver": min_sdk,
                "abi_gen": abi_gen,
                "installed": 1 if installed else 0,
                "update_available": 1 if upd else 0,
                "compatible": 1 if compat else 0,
                "recommended": 1 if recommended else 0,
                "asset_url": asset_url,
            }
        )

    # 1. App
    app_ent = ml.get("app") or {}
    app_m = manifests.get(str(app_ent.get("release_manifest_url") or ""))
    app_ver_rem = str((app_m or {}).get("version") or app_ent.get("version") or "")
    app_asset = pick_asset(app_m, "dmg")
    add_item(
        "app",
        str(app_ent.get("id") or "blacksmith"),
        str(app_ent.get("name") or "Blacksmith Desktop App"),
        "Application",
        str(app_ent.get("repo") or "frumplethrall/Blacksmith"),
        str((app_m or {}).get("description") or "Blacksmith native macOS desktop app."),
        args.app_ver or "",
        app_ver_rem,
        str(app_ent.get("min_sdk_version") or "0.4.0.0"),
        host_abi,
        True,
        str((app_asset or {}).get("url") or f"https://github.com/{app_ent.get('repo', 'frumplethrall/Blacksmith')}/releases/latest"),
    )

    # 2. Core Runtime
    core_ent = ml.get("core") or {}
    core_m = manifests.get(str(core_ent.get("release_manifest_url") or ""))
    core_ver_rem = str((core_m or {}).get("version") or core_ent.get("version") or "")
    core_asset = pick_asset(core_m, "runtime")
    add_item(
        "core",
        str(core_ent.get("id") or "blacksmith-forge"),
        str(core_ent.get("name") or "Blacksmith Forge Runtime"),
        "Core Runtime",
        str(core_ent.get("repo") or "frumplethrall/Blacksmith.forge"),
        str((core_m or {}).get("description") or "Metal 4 runtime, Smelter AIR compiler, Wine ingress, and Shopkeep Runner."),
        local["core_ver"],
        core_ver_rem,
        core_ver_rem or "0.4.0.0",
        int((core_m or {}).get("abi_gen") or core_ent.get("abi_gen") or host_abi),
        True,
        str((core_asset or {}).get("url") or ""),
    )

    # 3. Developer SDK
    sdk_ent = ml.get("sdk") or {}
    if sdk_ent:
        sdk_m = manifests.get(str(sdk_ent.get("release_manifest_url") or ""))
        sdk_ver_rem = str((sdk_m or {}).get("version") or sdk_ent.get("version") or "")
        sdk_asset = pick_asset(sdk_m, "sdk")
        add_item(
            "sdk",
            str(sdk_ent.get("id") or "blacksmith-sdk"),
            str(sdk_ent.get("name") or "Blacksmith SDK"),
            "Developer SDK",
            str(sdk_ent.get("repo") or "frumplethrall/Blacksmith.sdk"),
            str((sdk_m or {}).get("description") or "Standalone C23/C++20 Patron and Recomp SDK."),
            local["sdk_ver"],
            sdk_ver_rem,
            sdk_ver_rem or "0.4.0.0",
            int((sdk_m or {}).get("abi_gen") or sdk_ent.get("abi_gen") or host_abi),
            False,
            str((sdk_asset or {}).get("url") or ""),
        )

    # 4. Patrons
    for p in ml.get("patrons", []):
        pid = str(p.get("id") or "")
        pm = manifests.get(str(p.get("release_manifest_url") or ""))
        rem_ver = str((pm or {}).get("version") or p.get("version") or "")
        min_sdk = str((pm or {}).get("min_sdk_version") or p.get("min_sdk_version") or "0.4.0.0")
        abi_g = int((pm or {}).get("abi_gen") or p.get("abi_gen") or host_abi)
        asset = pick_asset(pm, "patron")
        add_item(
            "patron",
            pid,
            str(p.get("name") or pid),
            str(p.get("category") or "Patron"),
            str(p.get("repo") or ""),
            str(p.get("description") or ""),
            local["patrons"].get(pid, ""),
            rem_ver,
            min_sdk,
            abi_g,
            bool(p.get("recommended", False)),
            str((asset or {}).get("url") or ""),
        )

    # 5. Shelves
    for s in ml.get("shelves", []):
        sid = str(s.get("id") or "")
        sm = manifests.get(str(s.get("release_manifest_url") or ""))
        rem_ver = str(s.get("version") or "")
        if sm and sm.get("kind") == "shelf_catalog":
            for it in sm.get("items", []):
                if it.get("id") == sid and it.get("version"):
                    rem_ver = str(it["version"])
        asset = pick_asset(sm, "shelf", item_id=sid)
        add_item(
            "shelf",
            sid,
            str(s.get("name") or sid),
            str(s.get("shelf_kind") or "shelf"),
            str(s.get("repo") or ""),
            str(s.get("description") or ""),
            local["shelves"].get(sid, ""),
            rem_ver,
            "",
            host_abi,
            bool(s.get("recommended", False)),
            str((asset or {}).get("url") or ""),
        )

    # 6. Casts
    for c in ml.get("casts", []):
        cid = str(c.get("id") or "")
        cm = manifests.get(str(c.get("release_manifest_url") or ""))
        rem_ver = str((cm or {}).get("version") or c.get("version") or "")
        min_sdk = str((cm or {}).get("min_sdk_version") or c.get("min_sdk_version") or "0.4.0.0")
        abi_g = int((cm or {}).get("abi_gen") or c.get("abi_gen") or host_abi)
        asset = pick_asset(cm, "cast", item_id=cid)
        add_item(
            "cast",
            cid,
            str(c.get("name") or cid),
            "Scene Cast",
            str(c.get("repo") or ""),
            str(c.get("description") or ""),
            local["casts"].get(cid, ""),
            rem_ver,
            min_sdk,
            abi_g,
            False,
            str((asset or {}).get("url") or ""),
        )

    now_str = datetime.datetime.now().strftime("%H:%M:%S")
    checked_ok = 1 if (live_ml_ok or len(manifests) > 0 or args.offline) else 0
    err_note = "" if len(manifests) > 0 or args.offline else (warn_msg or "Offline — could not reach GitHub Releases")

    if args.json:
        print(
            json.dumps(
                {
                    "checked_ok": checked_ok,
                    "total_updates": total_updates,
                    "tab_alerts": tab_alerts,
                    "checked_at": now_str,
                    "error_msg": err_note,
                    "items": items,
                },
                indent=2,
            )
        )
        return 0

    print(
        f"SUMMARY\t{checked_ok}\t{total_updates}\t{tab_alerts}\t{sanitize_tsv(now_str)}\t{sanitize_tsv(err_note)}"
    )
    for it in items:
        print(
            "\t".join(
                [
                    "ITEM",
                    sanitize_tsv(it["kind"]),
                    sanitize_tsv(it["id"]),
                    sanitize_tsv(it["name"]),
                    sanitize_tsv(it["category"]),
                    sanitize_tsv(it["repo"]),
                    sanitize_tsv(it["installed_ver"]),
                    sanitize_tsv(it["remote_ver"]),
                    sanitize_tsv(it["min_sdk_ver"]),
                    str(it["abi_gen"]),
                    str(it["installed"]),
                    str(it["update_available"]),
                    str(it["compatible"]),
                    str(it["recommended"]),
                    sanitize_tsv(it["asset_url"]),
                    sanitize_tsv(it["description"]),
                ]
            )
        )
    return 0


def download_and_verify_asset(asset: dict, dest_file: Path) -> None:
    url = str(asset.get("url") or "")
    want_sha = str(asset.get("sha256") or "").lower()
    want_bytes = int(asset.get("bytes") or 0)
    if not url.startswith(("https://", "file://")):
        raise RuntimeError(f"Blocked non-HTTPS asset URL: {url}")
    if not SHA256_RE.match(want_sha) or want_bytes <= 0:
        raise RuntimeError("Release manifest missing valid SHA-256 or byte size")

    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=120) as resp, dest_file.open("wb") as out:
        shutil.copyfileobj(resp, out, 1024 * 1024)

    got_bytes = dest_file.stat().st_size
    if got_bytes != want_bytes:
        raise RuntimeError(f"Asset byte-size mismatch: got {got_bytes}, expected {want_bytes}")
    got_sha = sha256_file(dest_file)
    if got_sha != want_sha:
        raise RuntimeError(f"Asset SHA-256 mismatch: got {got_sha}, expected {want_sha}")


def atomic_replace_dir(src_dir: Path, dst_dir: Path) -> None:
    dst_dir.parent.mkdir(parents=True, exist_ok=True)
    backup = dst_dir.parent / f".{dst_dir.name}.bak.{os.getpid()}"
    if backup.exists():
        shutil.rmtree(backup)
    had_old = dst_dir.exists()
    if had_old:
        dst_dir.rename(backup)
    try:
        src_dir.rename(dst_dir)
    except Exception:
        if had_old and backup.exists() and not dst_dir.exists():
            backup.rename(dst_dir)
        raise
    if backup.exists():
        shutil.rmtree(backup, ignore_errors=True)


def run_checked(cmd: list[str], label: str) -> None:
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0:
        detail = (res.stderr or res.stdout or "").strip()
        raise RuntimeError(f"{label} failed: {detail}")


def resolve_cast_filename(item_id: str, asset_filename: str = "") -> str:
    cand = Path(asset_filename).name if asset_filename else ""
    if cand and cand.endswith(".bsmith") and "/" not in cand and "\\" not in cand and not cand.startswith("."):
        return cand
    safe_id = re.sub(r"[^A-Za-z0-9_.-]", "", item_id) or "cast"
    return f"{safe_id}.bsmith"


def install_verified_asset(
    kind: str, item_id: str, ver: str, asset_file: Path, app_data: Path,
    asset_filename: str = "",
) -> str:
    dirs = resolve_config_dirs(app_data)
    app_data.mkdir(parents=True, exist_ok=True)
    cache_dir = dirs["cache"] / "updates"
    cache_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="bs_stage_", dir=str(cache_dir)) as td:
        stage = Path(td)
        if kind == "core":
            unpack = stage / "Runtime"
            unpack.mkdir()
            run_checked(["/usr/bin/ditto", "-x", "-k", str(asset_file), str(unpack)], "ditto unpack Runtime")
            if not (unpack / "bin" / "blacksmith.bsmith").is_file() or not (
                unpack / "bin" / "bs_shopkeep_runner"
            ).is_file():
                raise RuntimeError("Runtime archive missing bin/blacksmith.bsmith or bin/bs_shopkeep_runner")
            for bsmith in unpack.rglob("*.bsmith"):
                run_checked(["codesign", "--verify", "--strict", str(bsmith)], f"codesign verify {bsmith.name}")
            if not (unpack / "VERSION").is_file():
                (unpack / "VERSION").write_text(f"{ver}\n", encoding="utf-8")
            dst_rt = dirs["forge"]
            atomic_replace_dir(unpack, dst_rt)
            return f"Installed Blacksmith Core Runtime {ver} -> {dst_rt}"

        if kind == "sdk":
            unpack = stage / "SDK"
            unpack.mkdir()
            run_checked(["tar", "-xzf", str(asset_file), "-C", str(unpack)], "tar extract SDK")
            if not (unpack / "share" / "blacksmith-sdk.mk").is_file() or not (
                unpack / "lib" / "blacksmith.bsmith"
            ).is_file():
                raise RuntimeError("SDK archive missing share/blacksmith-sdk.mk or lib/blacksmith.bsmith")
            for bsmith in (unpack / "lib").glob("*.bsmith"):
                run_checked(["codesign", "--verify", "--strict", str(bsmith)], f"codesign verify {bsmith.name}")
            dst_sdk = dirs["sdk"]
            pc = unpack / "lib" / "pkgconfig" / "blacksmith-sdk.pc"
            if pc.is_file():
                txt = pc.read_text(encoding="utf-8", errors="replace")
                txt = re.sub(r"^prefix=.*$", f"prefix={dst_sdk}", txt, flags=re.M)
                pc.write_text(txt, encoding="utf-8")
            if not (unpack / "VERSION").is_file():
                (unpack / "VERSION").write_text(f"{ver}\n", encoding="utf-8")
            atomic_replace_dir(unpack, dst_sdk)
            return f"Installed Blacksmith SDK {ver} -> {dst_sdk}"

        if kind == "patron":
            unpack = stage / "unpack"
            unpack.mkdir()
            run_checked(["/usr/bin/ditto", "-x", "-k", str(asset_file), str(unpack)], "ditto unpack Patron")
            bundles = sorted(p for p in unpack.iterdir() if p.is_dir() and p.name.endswith(".patron"))
            if len(bundles) != 1:
                raise RuntimeError(f"Expected 1 .patron bundle in archive, found {len(bundles)}")
            bundle = bundles[0]
            mc = parse_kv_conf(bundle / "Contents" / "Resources" / "manifest.conf")
            if not mc.get("stem") or not mc.get("version"):
                raise RuntimeError("Unpacked .patron missing valid Contents/Resources/manifest.conf")
            run_checked(["codesign", "--verify", "--deep", "--strict", str(bundle)], f"codesign verify {bundle.name}")
            patrons_dir = dirs["patrons"]
            patrons_dir.mkdir(parents=True, exist_ok=True)
            dst = patrons_dir / bundle.name
            atomic_replace_dir(bundle, dst)
            return f"Installed {bundle.name} {mc['version']} -> {dst}"

        if kind == "shelf":
            unpack = stage / "unpack"
            unpack.mkdir()
            run_checked(["/usr/bin/ditto", "-x", "-k", str(asset_file), str(unpack)], "ditto unpack Shelf")
            shelf_dirs = [p for p in unpack.iterdir() if p.is_dir() and (p / "shelf.conf").is_file()]
            if len(shelf_dirs) != 1:
                raise RuntimeError(f"Expected 1 shelf directory with shelf.conf, found {len(shelf_dirs)}")
            sdir = shelf_dirs[0]
            kv = parse_kv_conf(sdir / "shelf.conf")
            sid = kv.get("id") or sdir.name
            if item_id and sid != item_id:
                raise RuntimeError(f"Shelf id mismatch: got {sid!r}, expected {item_id!r}")
            shelves_dir = dirs["shelves"]
            shelves_dir.mkdir(parents=True, exist_ok=True)
            dst = shelves_dir / sid
            atomic_replace_dir(sdir, dst)
            return f"Installed Shelf {sid} {kv.get('version', ver)} -> {dst}"

        if kind == "cast":
            run_checked(["codesign", "--verify", "--strict", str(asset_file)], f"codesign verify {asset_file.name}")
            casts_dir = dirs["casts"]
            casts_dir.mkdir(parents=True, exist_ok=True)
            fname = resolve_cast_filename(item_id, asset_filename)
            tmp_dst = casts_dir / f".{fname}.new.{os.getpid()}"
            shutil.copy2(asset_file, tmp_dst)
            os.chmod(tmp_dst, 0o755)
            dst = casts_dir / fname
            tmp_dst.replace(dst)
            cid = fname[:-7]
            (casts_dir / f".{cid}.version").write_text(f"{ver}\n", encoding="utf-8")
            return f"Installed Cast {fname} {ver} -> {dst}"

        raise RuntimeError(f"Unsupported install kind: {kind}")


def cmd_install(args: argparse.Namespace) -> int:
    app_data = Path(args.app_data)
    kind = args.kind
    item_id = args.id

    manifest: dict | None = None
    if args.source_file:
        manifest = json.loads(Path(args.source_file).read_text(encoding="utf-8"))
    else:
        url = args.source_url or ""
        if not url and args.repo:
            norm = normalize_github_repo(args.repo)
            if not norm:
                print(f"ERR\tInvalid GitHub repository: {args.repo}")
                return 1
            url = f"https://github.com/{norm}/releases/latest/download/blacksmith-source.json"
        if not url and args.bundled_masterlist:
            ml, _, _ = load_masterlist(Path(args.bundled_masterlist), None, offline=False)
            if kind == "core":
                url = str((ml.get("core") or {}).get("release_manifest_url") or "")
            elif kind == "sdk":
                url = str((ml.get("sdk") or {}).get("release_manifest_url") or "")
            elif kind == "patron":
                ent = next((p for p in ml.get("patrons", []) if p.get("id") == item_id), None)
                url = str((ent or {}).get("release_manifest_url") or "")
            elif kind == "shelf":
                ent = next((s for s in ml.get("shelves", []) if s.get("id") == item_id), None)
                url = str((ent or {}).get("release_manifest_url") or "")
            elif kind == "cast":
                ent = next((c for c in ml.get("casts", []) if c.get("id") == item_id), None)
                url = str((ent or {}).get("release_manifest_url") or "")
        if not url:
            print(f"ERR\tNo release manifest URL found for {kind}:{item_id}")
            return 1
        manifest = fetch_json(url, timeout=15.0)
        if not manifest:
            print(f"ERR\tCould not download release manifest from {url}")
            return 1

    errs = validate_source_manifest(manifest, require_sha=True)
    if errs:
        print("ERR\tInvalid blacksmith-source.json: " + "; ".join(errs))
        return 1

    if kind in ("patron", "cast"):
        abi_g = int(manifest.get("abi_gen") or 0)
        if abi_g != int(args.host_abi_gen or DEFAULT_ABI_GEN):
            print(
                f"ERR\tIncompatible ABI generation: package requires ABI Gen {abi_g}, host is ABI Gen {args.host_abi_gen or DEFAULT_ABI_GEN}"
            )
            return 1

    asset: dict | None = None
    ver = str(manifest.get("version") or "")
    if manifest.get("kind") == "shelf_catalog":
        for it in manifest.get("items", []):
            if it.get("id") == item_id:
                ver = str(it.get("version") or ver)
                assets = it.get("assets") or []
                asset = assets[0] if assets else None
                break
    else:
        want_role = {"core": "runtime", "sdk": "sdk", "patron": "patron", "shelf": "shelf", "cast": "cast"}.get(kind, kind)
        for a in manifest.get("assets", []):
            if kind == "cast" and a.get("id") == item_id:
                asset = a
                break
            if a.get("role") == want_role:
                asset = a
                break
    if not asset:
        print(f"ERR\tNo matching '{kind}' asset found in release manifest for {item_id}")
        return 1

    dirs = resolve_config_dirs(app_data)
    cache_dir = dirs["cache"] / "updates"
    cache_dir.mkdir(parents=True, exist_ok=True)
    dl_file = cache_dir / f"dl_{os.getpid()}_{asset['filename']}"
    try:
        download_and_verify_asset(asset, dl_file)
        msg = install_verified_asset(
            kind, item_id, ver, dl_file, app_data,
            asset_filename=str(asset.get("filename") or ""),
        )
        print(f"OK\t{sanitize_tsv(msg)}")
        return 0
    except Exception as exc:
        print(f"ERR\t{sanitize_tsv(exc)}")
        return 1
    finally:
        if dl_file.exists():
            dl_file.unlink(missing_ok=True)


def cmd_validate_repo(args: argparse.Namespace) -> int:
    norm = normalize_github_repo(args.repo)
    if not norm:
        print("ERR\tEnter a valid GitHub repository (owner/repo or https://github.com/owner/repo)")
        return 1
    rel_url = f"https://github.com/{norm}/releases/latest/download/blacksmith-source.json"
    m = fetch_json(rel_url, timeout=10.0)
    if not m:
        raw_url = f"https://raw.githubusercontent.com/{norm}/main/blacksmith-source.json"
        raw_m = fetch_json(raw_url, timeout=8.0)
        if raw_m and raw_m.get("schema") == "blacksmith.source.v1":
            print(
                f"ERR\t{norm} has a valid blacksmith-source.json on main, but no published GitHub Release yet."
            )
            return 1
        print(
            f"ERR\t{norm} is not a recognized Blacksmith source (no valid blacksmith-source.json on its latest release)."
        )
        return 1

    errs = validate_source_manifest(m, require_sha=True)
    if errs:
        print("ERR\tInvalid blacksmith-source.json: " + "; ".join(errs))
        return 1
    kind = str(m.get("kind"))
    if kind not in ("patron", "shelf", "shelf_catalog"):
        print(f"ERR\tRepository kind '{kind}' cannot be added as a Patron or Shelf source.")
        return 1

    host_abi = int(args.host_abi_gen or DEFAULT_ABI_GEN)
    if kind == "shelf_catalog":
        first = (m.get("items") or [{}])[0]
        asset_url = str(((first.get("assets") or [{}])[0]).get("url") or "")
        print(
            "\t".join(
                [
                    "ITEM",
                    "shelf",
                    sanitize_tsv(first.get("id") or m.get("id")),
                    sanitize_tsv(first.get("name") or m.get("name")),
                    sanitize_tsv(first.get("shelf_kind") or "shelf"),
                    norm,
                    "",
                    sanitize_tsv(first.get("version") or m.get("version")),
                    "",
                    str(host_abi),
                    "0",
                    "0",
                    "1",
                    "0",
                    sanitize_tsv(asset_url),
                    sanitize_tsv(m.get("description") or ""),
                ]
            )
        )
        return 0

    abi_g = int(m.get("abi_gen") or host_abi)
    min_sdk = str(m.get("min_sdk_version") or "0.4.0.0")
    compat = 1 if is_abi_compatible(kind, abi_g, min_sdk, "", host_abi) else 0
    asset_url = str(((m.get("assets") or [{}])[0]).get("url") or "")
    print(
        "\t".join(
            [
                "ITEM",
                sanitize_tsv(kind),
                sanitize_tsv(m.get("id")),
                sanitize_tsv(m.get("name")),
                "Custom Source",
                norm,
                "",
                sanitize_tsv(m.get("version")),
                sanitize_tsv(min_sdk),
                str(abi_g),
                "0",
                "0",
                str(compat),
                "0",
                sanitize_tsv(asset_url),
                sanitize_tsv(m.get("description") or ""),
            ]
        )
    )
    return 0


def run_self_test() -> None:
    assert version_is_newer("0.2.0.0", "0.1.0.1")
    assert not version_is_newer("0.1.0.1", "0.1.0.1")
    assert not version_is_newer("0.1.0.0", "0.1.0.1")
    assert version_is_newer("11.3.1", "11.3.0")
    assert normalize_github_repo("https://github.com/frumplethrall/Blacksmith.vk.patron.git") == "frumplethrall/Blacksmith.vk.patron"
    assert normalize_github_repo("frumplethrall/Blacksmith.shelves") == "frumplethrall/Blacksmith.shelves"
    assert normalize_github_repo("https://evil.example.com/a/b") is None
    assert not is_abi_compatible("patron", 3, "0.4.0.0", "0.4.0.0", 4)
    assert is_abi_compatible("patron", 4, "0.4.0.0", "0.4.0.0", 4)
    assert not is_abi_compatible("patron", 4, "0.4.1.0", "0.4.0.0", 4)

    # Verify offline SHA-256 tamper rejection and shelf round-trip install
    with tempfile.TemporaryDirectory(prefix="bs_ml_st_") as td:
        root = Path(td)
        app_data = root / "AppData"
        shelf_src = root / "shelf_demo"
        shelf_src.mkdir()
        (shelf_src / "shelf.conf").write_text("id = shelf_demo\nversion = 1.2.3\nkind = runtime\n", encoding="utf-8")
        zpath = root / "shelf_demo.zip"
        run_checked(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(shelf_src), str(zpath)], "ditto self-test")
        good_sha = sha256_file(zpath)
        bad_asset = {"url": zpath.as_uri(), "sha256": "0" * 64, "bytes": zpath.stat().st_size}
        tamper_caught = False
        try:
            download_and_verify_asset(bad_asset, root / "dl_bad.zip")
        except RuntimeError as e:
            tamper_caught = "SHA-256 mismatch" in str(e)
        assert tamper_caught, "failed to catch SHA-256 tamper"

        good_asset = {"url": zpath.as_uri(), "sha256": good_sha, "bytes": zpath.stat().st_size}
        dl_ok = root / "dl_ok.zip"
        download_and_verify_asset(good_asset, dl_ok)
        msg = install_verified_asset("shelf", "shelf_demo", "1.2.3", dl_ok, app_data)
        assert "shelf_demo" in msg
        st = detect_local_state(app_data)
        assert st["shelves"].get("shelf_demo") == "1.2.3"
        assert resolve_cast_filename("vol", "vol.bsmith") == "vol.bsmith"
        assert resolve_cast_filename("vol", "") == "vol.bsmith"
        assert resolve_cast_filename("vol", "../evil/vol.bsmith") == "vol.bsmith"

    print("[PASS] bs_masterlist.py self-test verified (versioning, ABI gate, repo parser, SHA-256 tamper block, atomic install)")


def main() -> int:
    ap = argparse.ArgumentParser(description="Blacksmith Masterlist & Release Updater")
    ap.add_argument("--self-test", action="store_true")
    sub = ap.add_subparsers(dest="cmd")

    p_chk = sub.add_parser("check")
    p_chk.add_argument("--app-data", required=True)
    p_chk.add_argument("--bundled-masterlist", required=True)
    p_chk.add_argument("--app-ver", default="0.0.0.0")
    p_chk.add_argument("--host-abi-gen", type=int, default=DEFAULT_ABI_GEN)
    p_chk.add_argument("--masterlist-url", default="")
    p_chk.add_argument("--offline", action="store_true")
    p_chk.add_argument("--json", action="store_true")

    p_ins = sub.add_parser("install")
    p_ins.add_argument("--app-data", required=True)
    p_ins.add_argument("--bundled-masterlist", default="")
    p_ins.add_argument("--kind", required=True, choices=("core", "sdk", "patron", "shelf", "cast"))
    p_ins.add_argument("--id", required=True)
    p_ins.add_argument("--repo", default="")
    p_ins.add_argument("--source-url", default="")
    p_ins.add_argument("--source-file", default="")
    p_ins.add_argument("--host-abi-gen", type=int, default=DEFAULT_ABI_GEN)

    p_val = sub.add_parser("validate-repo")
    p_val.add_argument("--repo", required=True)
    p_val.add_argument("--host-abi-gen", type=int, default=DEFAULT_ABI_GEN)

    args = ap.parse_args()
    if args.self_test:
        run_self_test()
        return 0
    if args.cmd == "check":
        return cmd_check(args)
    if args.cmd == "install":
        return cmd_install(args)
    if args.cmd == "validate-repo":
        return cmd_validate_repo(args)
    ap.print_help()
    return 1


if __name__ == "__main__":
    sys.exit(main())
