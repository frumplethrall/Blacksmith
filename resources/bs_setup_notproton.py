#!/usr/bin/env python3
"""Blacksmith On-Demand Official NotProton Downloader & Installer.

Resolves the latest official release from NotProtonNot/NotProton (Sparkle
appcast.xml with GitHub Releases API fallback/SHA-256 verification), downloads
unmodified NotProton.zip into <app-data-dir>/Cache/notproton/, verifies its
bundle identifier and Apple code signature, atomically installs NotProton.app
into <applications-dir>/NotProton.app, and optionally opens NotProton.app so
the user can enable macOS Steam Compatibility Mode legitimately.

ZERO bundled GPL-3.0 NotProton binaries or code in Blacksmith.app;
ZERO hardcoded user paths; ZERO bypassing of macOS TCC or NotProton checks.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

NOTPROTON_APPCAST_URL = (
    "https://github.com/NotProtonNot/NotProton/releases/latest/download/appcast.xml"
)
NOTPROTON_API_URL = (
    "https://api.github.com/repos/NotProtonNot/NotProton/releases/latest"
)
NOTPROTON_ALLOWED_PREFIX = (
    "https://github.com/NotProtonNot/NotProton/releases/"
)
NOTPROTON_BUNDLE_ID = "com.notproton.NotProton"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"


def log(msg: str) -> None:
    print(msg, flush=True)


def run_step(cmd: list[str]) -> None:
    log(f"+ {' '.join(cmd)}")
    proc = subprocess.run(cmd)
    if proc.returncode != 0:
        raise RuntimeError(f"Command failed (exit {proc.returncode}): {' '.join(cmd)}")


def validate_release_url(url: str) -> str:
    if not url or not url.startswith(NOTPROTON_ALLOWED_PREFIX):
        raise RuntimeError(
            f"Refusing unexpected NotProton download URL (must start with {NOTPROTON_ALLOWED_PREFIX}): {url!r}"
        )
    if not url.endswith(".zip"):
        raise RuntimeError(f"Expected .zip NotProton release asset, got: {url!r}")
    return url


def parse_appcast_xml(xml_text: str) -> dict[str, object]:
    root = ET.fromstring(xml_text)
    item = root.find("./channel/item")
    if item is None:
        raise RuntimeError("NotProton appcast.xml missing <channel><item>")
    ver = (
        item.findtext(f"{{{SPARKLE_NS}}}shortVersionString")
        or item.findtext(f"{{{SPARKLE_NS}}}version")
        or item.findtext("title")
        or ""
    ).strip()
    enc = item.find("enclosure")
    if enc is None:
        raise RuntimeError("NotProton appcast.xml missing <enclosure>")
    url = validate_release_url((enc.attrib.get("url") or "").strip())
    raw_len = (enc.attrib.get("length") or "0").strip()
    length = int(raw_len) if raw_len.isdigit() else 0
    if not ver:
        raise RuntimeError("NotProton appcast.xml missing version")
    return {"version": ver, "url": url, "length": length, "sha256": ""}


def parse_github_release_json(json_text: str) -> dict[str, object]:
    data = json.loads(json_text)
    tag = str(data.get("tag_name") or data.get("name") or "").strip()
    ver = tag[1:] if tag.startswith("v") else tag
    for asset in data.get("assets") or []:
        name = str(asset.get("name") or "")
        if name.lower().endswith(".zip") and "notproton" in name.lower():
            url = validate_release_url(str(asset.get("browser_download_url") or "").strip())
            length = int(asset.get("size") or 0)
            digest = str(asset.get("digest") or "").strip()
            sha256 = digest[7:].lower() if digest.startswith("sha256:") else ""
            return {"version": ver or "latest", "url": url, "length": length, "sha256": sha256}
    raise RuntimeError("GitHub latest release contains no NotProton .zip asset")


def fetch_text(url: str, timeout: int = 20) -> str:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": "BlacksmithApp/0.1.6 (+https://github.com/NotProtonNot/NotProton)",
            "Accept": "application/xml, application/vnd.github+json, */*",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="replace")


def resolve_latest_release() -> dict[str, object]:
    info: dict[str, object] | None = None
    appcast_err: Exception | None = None
    try:
        info = parse_appcast_xml(fetch_text(NOTPROTON_APPCAST_URL))
    except Exception as exc:
        appcast_err = exc

    try:
        gh = parse_github_release_json(fetch_text(NOTPROTON_API_URL, timeout=12))
        if info is None:
            info = gh
        elif gh.get("version") == info.get("version") and gh.get("sha256"):
            info["sha256"] = gh["sha256"]
    except Exception:
        if info is None:
            raise RuntimeError(
                f"Unable to reach NotProtonNot/NotProton releases ({appcast_err})"
            ) from appcast_err
    return info


def file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest().lower()


def verify_archive(zip_path: Path, expected_len: int, expected_sha256: str) -> None:
    if not zip_path.is_file():
        raise RuntimeError(f"Archive missing: {zip_path}")
    actual_len = zip_path.stat().st_size
    if expected_len > 0 and actual_len != expected_len:
        raise RuntimeError(
            f"NotProton.zip size mismatch: got {actual_len} bytes, expected {expected_len}"
        )
    if expected_sha256:
        actual_sha = file_sha256(zip_path)
        if actual_sha != expected_sha256.lower():
            raise RuntimeError(
                f"NotProton.zip SHA-256 mismatch: got {actual_sha}, expected {expected_sha256}"
            )


def find_notproton_app(extract_dir: Path) -> Path:
    direct = extract_dir / "NotProton.app"
    if direct.is_dir():
        return direct
    for p in sorted(extract_dir.glob("**/NotProton.app")):
        if p.is_dir() and "__MACOSX" not in p.parts:
            return p
    raise RuntimeError(f"Extracted archive did not contain NotProton.app in {extract_dir}")


def validate_app_bundle(app_bundle: Path, verify_codesign: bool) -> str:
    plist_path = app_bundle / "Contents" / "Info.plist"
    if not plist_path.is_file():
        raise RuntimeError(f"Invalid NotProton.app: missing {plist_path}")
    with plist_path.open("rb") as fh:
        pl = plistlib.load(fh)
    bid = str(pl.get("CFBundleIdentifier") or "")
    if bid != NOTPROTON_BUNDLE_ID:
        raise RuntimeError(
            f"Unexpected bundle identifier {bid!r} (expected {NOTPROTON_BUNDLE_ID!r})"
        )
    ver = str(pl.get("CFBundleShortVersionString") or pl.get("CFBundleVersion") or "")
    if verify_codesign:
        proc = subprocess.run(
            ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app_bundle)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"codesign verification failed on downloaded NotProton.app: {proc.stderr.strip()}"
            )
    return ver


def atomic_install_app(src_app: Path, apps_dir: Path) -> Path:
    apps_dir.mkdir(parents=True, exist_ok=True)
    target = apps_dir / "NotProton.app"
    pid = os.getpid()
    stage = apps_dir / f".NotProton.app.staging.{pid}"
    backup = apps_dir / f".NotProton.app.old.{pid}"
    for p in (stage, backup):
        if p.exists() or p.is_symlink():
            shutil.rmtree(p)

    # Copy onto the target volume first so os.replace/rename is atomic on APFS.
    cp = subprocess.run(["/bin/cp", "-cR", str(src_app), str(stage)])
    if cp.returncode != 0:
        if stage.exists():
            shutil.rmtree(stage)
        run_step(["/bin/cp", "-R", str(src_app), str(stage)])

    had_existing = target.exists() or target.is_symlink()
    try:
        if had_existing:
            target.rename(backup)
        stage.rename(target)
    except Exception:
        if had_existing and backup.exists() and not target.exists():
            backup.rename(target)
        if stage.exists():
            shutil.rmtree(stage, ignore_errors=True)
        raise

    if had_existing and backup.exists():
        shutil.rmtree(backup, ignore_errors=True)
    return target


def install_from_zip(
    zip_path: Path,
    apps_dir: Path,
    expected_len: int = 0,
    expected_sha256: str = "",
    verify_codesign: bool = True,
) -> tuple[Path, str]:
    verify_archive(zip_path, expected_len, expected_sha256)
    tmp_dir = Path(tempfile.mkdtemp(prefix="bs-notproton-extract-"))
    try:
        log(f"[2/4] Extracting {zip_path.name}…")
        run_step(["/usr/bin/ditto", "-xk", str(zip_path), str(tmp_dir)])
        extracted = find_notproton_app(tmp_dir)
        log("[3/4] Validating NotProton.app bundle identifier & signature…")
        bundle_ver = validate_app_bundle(extracted, verify_codesign=verify_codesign)
        log(f"[4/4] Installing NotProton.app (v{bundle_ver or 'unknown'}) into {apps_dir}…")
        installed = atomic_install_app(extracted, apps_dir)
        return installed, bundle_ver
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def run_self_test() -> int:
    sample_xml = (
        '<?xml version="1.0" standalone="yes"?>'
        '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
        "<channel><item><title>1.3.1</title>"
        "<sparkle:shortVersionString>1.3.1</sparkle:shortVersionString>"
        '<enclosure url="https://github.com/NotProtonNot/NotProton/releases/download/v1.3.1/NotProton.zip"'
        ' length="12345" type="application/octet-stream"/>'
        "</item></channel></rss>"
    )
    parsed = parse_appcast_xml(sample_xml)
    assert parsed["version"] == "1.3.1" and parsed["length"] == 12345

    bad_xml = sample_xml.replace(
        "https://github.com/NotProtonNot/NotProton/releases/download/v1.3.1/NotProton.zip",
        "https://evil.example.com/NotProton.zip",
    )
    rejected = False
    try:
        parse_appcast_xml(bad_xml)
    except RuntimeError:
        rejected = True
    assert rejected, "non-NotProton URL was not rejected"

    with tempfile.TemporaryDirectory(prefix="bs-np-selftest-") as td:
        root = Path(td)
        apps = root / "Applications"
        apps.mkdir()
        # Pre-populate older NotProton.app to verify atomic upgrade replacement
        old_app = apps / "NotProton.app" / "Contents"
        old_app.mkdir(parents=True)
        (old_app / "old.txt").write_text("OLD", encoding="utf-8")

        mock_zip = root / "NotProton-mock.zip"
        plist_bytes = plistlib.dumps(
            {
                "CFBundleIdentifier": NOTPROTON_BUNDLE_ID,
                "CFBundleShortVersionString": "1.3.1",
            }
        )
        with zipfile.ZipFile(mock_zip, "w") as zf:
            zf.writestr("NotProton.app/Contents/Info.plist", plist_bytes)
            zf.writestr("NotProton.app/Contents/MacOS/NotProtonApp", b"MOCK")

        sha = file_sha256(mock_zip)
        sz = mock_zip.stat().st_size
        installed, ver = install_from_zip(
            mock_zip,
            apps,
            expected_len=sz,
            expected_sha256=sha,
            verify_codesign=False,
        )
        assert installed == apps / "NotProton.app"
        assert ver == "1.3.1"
        assert not (installed / "Contents" / "old.txt").exists()
        assert (installed / "Contents" / "MacOS" / "NotProtonApp").is_file()
    log("[PASS] bs_setup_notproton self-test verified (appcast parse, URL pin, SHA-256, atomic swap)")
    return 0


def resolve_cache_dir(app_data: Path) -> Path:
    val = ""
    conf = app_data / "Config" / "blacksmith.conf"
    if conf.is_file():
        for raw in conf.read_text(encoding="utf-8", errors="replace").splitlines():
            ln = raw.split("#", 1)[0].strip()
            if "=" in ln:
                k, v = ln.split("=", 1)
                if k.strip().lower() == "cache_dir" and v.strip():
                    val = v.strip()
    def_root = (Path.home() / "Library" / "Application Support" / "Blacksmith").resolve()
    env_root = os.environ.get("BLACKSMITH_DIR") or os.environ.get("BLACKSMITH_APP_DATA_DIR") or ""
    if (app_data.expanduser().resolve() == def_root or
            (bool(env_root) and Path(env_root).expanduser().resolve() == app_data.expanduser().resolve())) and os.environ.get("BLACKSMITH_CACHE_DIR"):
        val = os.environ["BLACKSMITH_CACHE_DIR"]
    return Path(val).expanduser() if val else (app_data / "Cache")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--app-data-dir", type=Path, default=None)
    ap.add_argument("--applications-dir", type=Path, default=Path("/Applications"))
    ap.add_argument("--zip", type=Path, default=None, help="Install from a local NotProton.zip")
    ap.add_argument("--check-latest", action="store_true")
    ap.add_argument("--open-app", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    if args.check_latest:
        info = resolve_latest_release()
        log(f"VERSION={info['version']}")
        log(f"URL={info['url']}")
        log(f"LENGTH={info['length']}")
        log(f"SHA256={info['sha256']}")
        return 0

    if not args.app_data_dir:
        raise RuntimeError("--app-data-dir is required unless using --check-latest or --self-test")

    cache_dir = resolve_cache_dir(args.app_data_dir) / "notproton"
    cache_dir.mkdir(parents=True, exist_ok=True)

    expected_len = 0
    expected_sha = ""
    if args.zip:
        zip_path = args.zip
        log(f"[1/4] Using local NotProton archive: {zip_path}")
    else:
        log("[1/4] Checking latest official NotProton release from github.com/NotProtonNot/NotProton…")
        info = resolve_latest_release()
        ver = str(info["version"])
        url = str(info["url"])
        expected_len = int(info["length"] or 0)
        expected_sha = str(info["sha256"] or "")
        zip_path = cache_dir / f"NotProton-{ver}.zip"

        need_download = True
        if zip_path.is_file():
            try:
                verify_archive(zip_path, expected_len, expected_sha)
                log(f"[1/4] Using verified cached NotProton v{ver}: {zip_path}")
                need_download = False
            except RuntimeError:
                zip_path.unlink(missing_ok=True)

        if need_download:
            log(f"[1/4] Downloading official NotProton v{ver} from {url}…")
            tmp_zip = zip_path.with_suffix(".zip.part")
            run_step(["/usr/bin/curl", "-fL", "--progress-bar", "-o", str(tmp_zip), url])
            verify_archive(tmp_zip, expected_len, expected_sha)
            tmp_zip.replace(zip_path)

    installed, bundle_ver = install_from_zip(
        zip_path,
        args.applications_dir,
        expected_len=expected_len,
        expected_sha256=expected_sha,
        verify_codesign=True,
    )
    log(f"DONE: Installed official NotProton v{bundle_ver} -> {installed}")

    if args.open_app:
        log("Opening NotProton.app — click Install inside NotProton to unlock Steam Compatibility Mode,")
        log("then return to Blacksmith and click Configure Steam Default.")
        subprocess.run(["/usr/bin/open", "-a", str(installed)], check=False)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        log(f"[FAIL] {exc}")
        sys.exit(1)
