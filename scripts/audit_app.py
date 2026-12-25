#!/usr/bin/env python3
"""
BlacksmithApp Standalone Architectural & Packaging Audit.
Verifies Swift-only UI, pure-C23 sealed headers, zero mutable globals,
zero raw libc memory bypasses, strict dynamic `@rpath/blacksmith.bsmith`
linkage (0 static Blacksmith `.a` archives), `.patron`/`.nibble` UTIs,
zero `/Users/` leaks, `.bsmith` MH_DYLIB + codesign integrity, and
`codesign --verify --deep --strict` on Blacksmith.app.
"""
import argparse
import glob
import os
import plistlib
import re
import subprocess
import sys

RAW_MEM_RE = re.compile(
    r"(?:^|[^A-Za-z0-9_])(memcpy|memmove|memset|malloc|calloc|realloc|free)\s*\("
)
SWIFT_UNSAFE_ZERO_IDX_RE = re.compile(r"\.[A-Za-z_][A-Za-z0-9_]*\s*\[\s*0\s*\]")
SWIFT_NSWINDOW_INIT_RE = re.compile(r"\bNSWindow\s*\(")
SWIFT_RELEASED_FALSE_RE = re.compile(r"\.isReleasedWhenClosed\s*=\s*false\b")
SWIFT_NSHOSTING_INIT_RE = re.compile(r"\bNSHostingView\s*\(")
SWIFT_SIZING_EMPTY_RE = re.compile(r"\.sizingOptions\s*=\s*\[\s*\]")
SWIFT_VERTICAL_FIXEDSIZE_RE = re.compile(r"\.fixedSize\s*\(\s*horizontal\s*:\s*false\s*,\s*vertical\s*:\s*true\s*\)")
SWIFT_OPGROUP_MANUAL_RE = re.compile(r"\bopGroup\.(?:enter|leave)\s*\(")
SWIFT_APP_ICON_OVERRIDE_RE = re.compile(r"\.applicationIconImage\s*=")
SWIFT_UI_VIEW_FILES = (
    "src/bs_app_tabs_core.swift",
    "src/bs_app_tabs_tools.swift",
    "src/bs_app_tab_dev.swift",
    "src/bs_app_tab_config.swift",
    "src/bs_app_modals.swift",
    "src/bs_app_selftest_ui.swift",
    "src/bs_app_hotkeys_view.swift",
    "src/bs_app_temper_view.swift",
    "src/bs_app_updates_ui.swift",
)
SWIFT_RAW_UI_PATH_RE = re.compile(
    r"\\\(\s*(?:"
    r"model\.(?:appDataDir|patronsDir|forgeDir|logsDir|configDir|cacheDir|shelvesDir|castsDir|runnersDir|"
    r"patronsConfPath|devFlagsConfPath|hotkeysConfPath|sdkDir|sdkInfo\.installPath|"
    r"homeDir)|"
    r"[A-Za-z_][A-Za-z0-9_]*\.(?:fullPath|blacksmithDir|nibblerDir)"
    r")\s*\)|"
    r"\bText\(\s*(?:"
    r"model\.(?:appDataDir|patronsDir|forgeDir|logsDir|configDir|cacheDir|shelvesDir|castsDir|runnersDir|"
    r"patronsConfPath|devFlagsConfPath|hotkeysConfPath|sdkDir|sdkInfo\.installPath)|"
    r"[A-Za-z_][A-Za-z0-9_]*\.(?:fullPath|blacksmithDir|nibblerDir|path)"
    r")\s*\)|"
    r"Library/Application Support/Blacksmith"
)
STATIC_INLINE_OR_LEAK_RE = re.compile(
    r"^[ \t]*static[ \t]+(?:inline[ \t]+)?[A-Za-z_]|"
    r"^[ \t]*struct[ \t]+bs_app_(?:installer|patrons)[ \t]*\{",
    re.MULTILINE,
)
SWIFT_META_RE = re.compile(
    r" (_OBJC_(?:META)?CLASS_\$__TtC|"
    r"l_keypath_once(?:\.[0-9]+)?$|"
    r"_\$s[A-Za-z0-9_]+(?:CMf|CMm|CN|VN|ML|Ml|MI|Md|WL|McMK|Mf|Mc|Mn|Mp|WV|vpWvd)$)"
)


def strip_c_comments(text: str) -> str:
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def run_cmd(cmd):
    return subprocess.run(cmd, capture_output=True, text=True)


def verify_source_text(rel: str, text: str) -> list[str]:
    errs = []
    if rel.endswith(".c"):
        cleaned = strip_c_comments(text)
        for ln_no, ln in enumerate(cleaned.splitlines(), 1):
            if RAW_MEM_RE.search(ln):
                errs.append(f"{rel}:{ln_no}: raw libc mem/heap call (use bs_mem_host_* / bs_mem_*)")
    if rel.startswith("src/") and rel.endswith(".swift"):
        cleaned = strip_c_comments(text)
        lines = cleaned.splitlines()
        for ln_no, ln in enumerate(lines, 1):
            if SWIFT_UNSAFE_ZERO_IDX_RE.search(ln):
                errs.append(f"{rel}:{ln_no}: unchecked '[0]' Swift subscript (use .first instead)")
            if SWIFT_NSWINDOW_INIT_RE.search(ln):
                window_block = "\n".join(lines[ln_no - 1:ln_no + 15])
                if not SWIFT_RELEASED_FALSE_RE.search(window_block):
                    errs.append(
                        f"{rel}:{ln_no}: programmatic NSWindow must set isReleasedWhenClosed = false "
                        "(prevents AppKit over-release / EXC_BAD_ACCESS under Swift ARC)"
                    )
            if SWIFT_NSHOSTING_INIT_RE.search(ln):
                host_block = "\n".join(lines[ln_no - 1:ln_no + 6])
                if not SWIFT_SIZING_EMPTY_RE.search(host_block):
                    errs.append(
                        f"{rel}:{ln_no}: NSHostingView must set sizingOptions = [] "
                        "(prevents SwiftUI minSize queries from expanding NSWindow offscreen)"
                    )
            if rel in ("src/bs_app_modals.swift", "src/bs_app_selftest_ui.swift") and SWIFT_VERTICAL_FIXEDSIZE_RE.search(ln):
                errs.append(
                    f"{rel}:{ln_no}: .fixedSize(horizontal: false, vertical: true) forbidden in modal overlays "
                    "(use explicit .frame(width:) + .frame(maxWidth: .infinity, alignment: .leading))"
                )
            if SWIFT_OPGROUP_MANUAL_RE.search(ln):
                errs.append(
                    f"{rel}:{ln_no}: manual opGroup.enter()/leave() forbidden "
                    "(use .async(group: opGroup) so leave() cannot deadlock on DispatchQueue.main)"
                )
            if SWIFT_APP_ICON_OVERRIDE_RE.search(ln):
                errs.append(
                    f"{rel}:{ln_no}: manual applicationIconImage assignment forbidden "
                    "(bypasses macOS IconServices squircle masking; rely on Info.plist CFBundleIconFile)"
                )
            if rel in SWIFT_UI_VIEW_FILES and SWIFT_RAW_UI_PATH_RE.search(ln):
                errs.append(f"{rel}:{ln_no}: raw unredacted filesystem path in UI view (wrap with model.displayPath(...))")
    if rel.startswith("include/") and rel.endswith(".h"):
        if STATIC_INLINE_OR_LEAK_RE.search(text):
            errs.append(f"{rel}: static inline or opaque struct body leaked in public header")
    return errs


def verify_otool_app_deps(otool_stdout: str) -> list[str]:
    errs = []
    deps = [ln.strip().split()[0] for ln in otool_stdout.splitlines()[1:] if ln.strip()]
    if "@rpath/blacksmith.bsmith" not in deps:
        errs.append("Blacksmith binary does not dynamically link @rpath/blacksmith.bsmith")
    for dep in deps:
        if not dep.startswith(("/System/", "/usr/lib/", "@rpath/", "@loader_path/")):
            errs.append(f"non-system dylib dependency: {dep}")
        if dep.endswith(".dylib") and not dep.startswith(("/System/", "/usr/lib/")):
            errs.append(f"legacy non-system .dylib dependency (must use .bsmith): {dep}")
    return errs


def parse_app_version_header(path: str) -> dict[str, str]:
    out = {}
    if not os.path.isfile(path):
        return out
    txt = open(path).read()
    for key in ("BS_APP_VER_STRING", "BS_APP_PLIST_SHORT_VER", "BS_APP_PLIST_BUILD_VER"):
        m = re.search(rf'^\s*#define\s+{key}\s+"([^"]+)"', txt, re.MULTILINE)
        if m:
            out[key] = m.group(1)
    return out


HUNK_HDR_RE = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def verify_unified_patch_text(name: str, text: str) -> list[str]:
    errs = []
    lines = text.splitlines()
    i, n = 0, len(lines)
    hunks = 0
    while i < n:
        m = HUNK_HDR_RE.match(lines[i])
        if not m:
            i += 1
            continue
        hunks += 1
        old_n = int(m.group(2)) if m.group(2) is not None else 1
        new_n = int(m.group(4)) if m.group(4) is not None else 1
        hdr_ln = i + 1
        i += 1
        got_old, got_new = 0, 0
        while i < n:
            ln = lines[i]
            if ln.startswith(("@@ ", "--- ", "+++ ", "diff --git ", "diff -ruN ", "diff -u ", "index ", "new file mode", "deleted file mode")):
                break
            if ln.startswith("\\ No newline"):
                i += 1
                continue
            if ln.startswith("-"):
                got_old += 1
            elif ln.startswith("+"):
                got_new += 1
            elif ln.startswith(" ") or ln == "":
                got_old += 1
                got_new += 1
            else:
                errs.append(f"{name}:{i + 1}: unexpected line in unified diff hunk: {ln!r}")
            i += 1
        if got_old != old_n or got_new != new_n:
            errs.append(f"{name}:{hdr_ln}: malformed hunk header ({old_n},{new_n}) != actual ({got_old},{got_new})")
    if hunks == 0:
        errs.append(f"{name}: patch contains zero unified diff hunks")
    return errs


def verify_plist_version(pl: dict, expected: dict[str, str]) -> list[str]:
    errs = []
    checks = (
        ("CFBundleShortVersionString", "BS_APP_PLIST_SHORT_VER"),
        ("CFBundleVersion", "BS_APP_PLIST_BUILD_VER"),
        ("BSFullVersion", "BS_APP_VER_STRING"),
    )
    for plist_k, hdr_k in checks:
        want = expected.get(hdr_k)
        got = pl.get(plist_k)
        if not want:
            errs.append(f"include/bs_app_version.h missing {hdr_k}")
        elif got != want:
            errs.append(f"Contents/Info.plist {plist_k}={got!r} != {hdr_k}={want!r}")
    return errs


def run_self_test():
    if not verify_source_text("src/x.c", "void *p = malloc(16);\n"):
        sys.exit("[FAIL] audit_app self-test: missed raw malloc()")
    if verify_source_text("src/x.c", "/* malloc(16) */\nvoid *p = bs_mem_host_alloc(NULL, 16, 8);\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on bs_mem_host_alloc")
    if not verify_source_text("include/bs_app_x.h", "static inline int f(void) { return 0; }\n"):
        sys.exit("[FAIL] audit_app self-test: missed header static inline")
    if not verify_otool_app_deps("bin:\n\t/usr/lib/libSystem.B.dylib\n"):
        sys.exit("[FAIL] audit_app self-test: missed absent @rpath/blacksmith.bsmith")
    if not verify_otool_app_deps("bin:\n\t@rpath/blacksmith.bsmith\n\t/opt/homebrew/lib/libfoo.dylib\n"):
        sys.exit("[FAIL] audit_app self-test: missed non-system dylib")
    if verify_otool_app_deps(
        "bin:\n\t@rpath/blacksmith.bsmith\n\t/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit\n"
        "\t/usr/lib/libSystem.B.dylib\n"
    ):
        sys.exit("[FAIL] audit_app self-test: false positive on clean otool output")
    if SWIFT_META_RE.search("00000000 (__DATA,__bss) non-external _$s9BsAppMain7gBadVarSivp"):
        sys.exit("[FAIL] audit_app self-test: false negative on Swift module mutable global (vp)")
    if SWIFT_META_RE.search("00000000 (__DATA,__bss) non-external _$s9BsAppMain4TypeV7badStatSivpZ"):
        sys.exit("[FAIL] audit_app self-test: false negative on Swift static mutable global (vpZ)")
    if not SWIFT_META_RE.search("00000000 (__DATA,__bss) non-external _$s9BsAppMain10BSAppModelCMl"):
        sys.exit("[FAIL] audit_app self-test: false positive on Swift metadata init cache (Ml)")
    if not verify_source_text("src/view.swift", "let x = model.nibbles[0].fullPath\n"):
        sys.exit("[FAIL] audit_app self-test: missed unchecked Swift [0] subscript")
    if verify_source_text("src/view.swift", "let x = model.nibbles.first?.fullPath ?? \"\"\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on safe .first access")
    if not verify_source_text("src/main.swift", "let w = NSWindow(contentRect: r, styleMask: s, backing: .buffered, defer: false)\nw.delegate = self\n"):
        sys.exit("[FAIL] audit_app self-test: missed programmatic NSWindow without isReleasedWhenClosed = false")
    if verify_source_text("src/main.swift", "let w = NSWindow(contentRect: r, styleMask: s, backing: .buffered, defer: false)\nw.isReleasedWhenClosed = false\nw.delegate = self\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on NSWindow with isReleasedWhenClosed = false")
    if not verify_source_text("src/main.swift", "window.contentView = NSHostingView(rootView: v)\n"):
        sys.exit("[FAIL] audit_app self-test: missed NSHostingView without sizingOptions = []")
    if verify_source_text("src/main.swift", "let hv = NSHostingView(rootView: v)\nhv.sizingOptions = []\nwindow.contentView = hv\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on NSHostingView with sizingOptions = []")
    if not verify_source_text("src/bs_app_modals.swift", "Text(s).fixedSize(horizontal: false, vertical: true)\n"):
        sys.exit("[FAIL] audit_app self-test: missed vertical fixedSize in modal overlay")
    if verify_source_text("src/bs_app_modals.swift", "Text(s).frame(maxWidth: .infinity, alignment: .leading)\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on bounded modal text")
    if not verify_source_text("src/upd.swift", "opGroup.enter()\nDispatchQueue.main.async { self.opGroup.leave() }\n"):
        sys.exit("[FAIL] audit_app self-test: missed manual opGroup.enter()/leave()")
    if verify_source_text("src/upd.swift", "DispatchQueue.global(qos: .userInitiated).async(group: opGroup) {}\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on async(group: opGroup)")
    if not verify_source_text("src/main.swift", "NSApplication.shared.applicationIconImage = img\n"):
        sys.exit("[FAIL] audit_app self-test: missed manual applicationIconImage assignment")
    if verify_source_text("src/main.swift", "let cur = NSApplication.shared.applicationIconImage\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on reading applicationIconImage")
    if not verify_source_text("src/bs_app_tabs_core.swift", 'Text("Config: \\(model.patronsConfPath)")\n'):
        sys.exit("[FAIL] audit_app self-test: missed raw unredacted path interpolation in SwiftUI view")
    if not verify_source_text("src/bs_app_tabs_tools.swift", "Text(game.blacksmithDir)\n"):
        sys.exit("[FAIL] audit_app self-test: missed raw unredacted Text(path) in SwiftUI view")
    if not verify_source_text("src/bs_app_tab_config.swift", 'Text("~/Library/Application Support/Blacksmith")\n'):
        sys.exit("[FAIL] audit_app self-test: missed hardcoded Library/Application Support/Blacksmith path in UI view")
    if verify_source_text("src/bs_app_tabs_tools.swift", "Text(model.displayPath(game.blacksmithDir))\n"):
        sys.exit("[FAIL] audit_app self-test: false positive on displayPath()-wrapped SwiftUI view")
    exp_v = {"BS_APP_PLIST_SHORT_VER": "0.1.5", "BS_APP_PLIST_BUILD_VER": "0", "BS_APP_VER_STRING": "0.1.5.0"}
    if not verify_plist_version({"CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "1"}, exp_v):
        sys.exit("[FAIL] audit_app self-test: missed Info.plist version drift")
    if verify_plist_version({"CFBundleShortVersionString": "0.1.5", "CFBundleVersion": "0", "BSFullVersion": "0.1.5.0"}, exp_v):
        sys.exit("[FAIL] audit_app self-test: false positive on matching Info.plist version")
    bad_patch = "--- a/x.c\n+++ b/x.c\n@@ -1,2 +1,3 @@\n a\n+b\n+c\n d\n"
    if not verify_unified_patch_text("bad.patch", bad_patch):
        sys.exit("[FAIL] audit_app self-test: missed malformed unified diff hunk line count")
    good_patch = "--- a/x.c\n+++ b/x.c\n@@ -1,2 +1,4 @@\n a\n+b\n+c\n d\n"
    if verify_unified_patch_text("good.patch", good_patch):
        sys.exit("[FAIL] audit_app self-test: false positive on valid unified diff")
    print("[PASS] BlacksmithApp audit self-test verified (0 false positives)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--sdk", default=os.path.expanduser("~/Library/Application Support/Blacksmith/SDK"))
    ap.add_argument("--app", default="build/Blacksmith.app")
    ap.add_argument("--expect-runtime", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        run_self_test()
        return

    errs = []

    # 1. Language policy & source hygiene
    legacy_objc = sorted(glob.glob("src/*.m") + glob.glob("src/*.mm"))
    if legacy_objc:
        errs.append(f"forbidden ObjC/ObjC++ files in src/ (Swift + pure C23 only): {legacy_objc}")

    for path in sorted(glob.glob("include/*.h") + glob.glob("src/*.c") + glob.glob("src/*.swift")):
        txt = open(path).read()
        lines = txt.count("\n") + (0 if txt.endswith("\n") else 1)
        if lines > 1800:
            errs.append(f"{path}: {lines} lines exceeds 1800L ceiling")
        errs.extend(verify_source_text(path, txt))

    # 2. Standalone pure-C23 header parse against BLACKSMITH_SDK only
    sdk_inc = os.path.join(args.sdk, "include")
    for h in sorted(glob.glob("include/*.h")):
        res = run_cmd(
            ["clang", "-arch", "arm64", "-std=c23", "-Wall", "-Wextra", "-Werror",
             "-x", "c", "-fsyntax-only", "-Iinclude", f"-I{sdk_inc}", h]
        )
        if res.returncode != 0:
            errs.append(f"{h}: C23 parse against SDK failed:\n{res.stderr.strip()}")

    # 3. Rule-6 zero mutable globals across all compiled objects
    objs = sorted(glob.glob("build/obj/*.o"))
    if len(objs) < 4:
        errs.append(f"vacuous object scan (expected >=4 build/obj/*.o, found {len(objs)})")
    for o in objs:
        nm = run_cmd(["nm", "-m", o])
        if nm.returncode != 0:
            errs.append(f"nm -m failed on {o}: {nm.stderr}")
            continue
        for ln in nm.stdout.splitlines():
            if not re.search(r"__DATA,__(?:data|bss|common)", ln):
                continue
            if "__DATA,__const" in ln or "__OBJC_PROTOCOL_" in ln or "non-external ltmp" in ln:
                continue
            if SWIFT_META_RE.search(ln):
                continue
            errs.append(f"mutable global in {o}: {ln.strip()}")

    # 4. Dynamic `@rpath/blacksmith.bsmith` linkage & bundle binaries
    app_bin = os.path.join(args.app, "Contents", "MacOS", "Blacksmith")
    if not os.path.isfile(app_bin):
        errs.append(f"missing app executable {app_bin}")
    else:
        ot = run_cmd(["otool", "-L", app_bin])
        if ot.returncode != 0:
            errs.append(f"otool -L failed on {app_bin}")
        else:
            errs.extend(verify_otool_app_deps(ot.stdout))
        # Verify zero static Blacksmith symbols baked into app binary
        nm_def = run_cmd(["nm", "-gU", app_bin])
        baked = [
            ln.split()[-1]
            for ln in nm_def.stdout.splitlines()
            if len(ln.split()) >= 3
            and re.match(r"^_bs_(?:mem|os|shopkeep|host|forge|core)_", ln.split()[-1])
        ]
        if baked:
            errs.append(f"Blacksmith static symbols baked into {app_bin} (must link blacksmith.bsmith): {baked[:6]}")

    # 5. Bundled .bsmith libraries + optional full runtime payload
    bsmith_files = sorted(
        glob.glob(os.path.join(args.app, "Contents", "Resources", "**", "*.bsmith"), recursive=True)
    )
    if not bsmith_files:
        errs.append("no .bsmith libraries staged inside Blacksmith.app/Contents/Resources/")
    for bf in bsmith_files:
        hv = run_cmd(["otool", "-hv", bf])
        if hv.returncode != 0 or "DYLIB" not in hv.stdout:
            errs.append(f"{bf}: must be Mach-O MH_DYLIB")
        ot = run_cmd(["otool", "-L", bf])
        for ln in ot.stdout.splitlines()[1:]:
            dep = ln.strip().split()[0]
            if dep and not dep.startswith(("/System/", "/usr/lib/", "@rpath/", "@loader_path/")):
                errs.append(f"{bf}: non-system dylib dependency {dep}")
        cs = run_cmd(["codesign", "--verify", "--strict", bf])
        if cs.returncode != 0:
            errs.append(f"{bf}: codesign --verify --strict failed: {cs.stderr.strip()}")

    # Always enforce minimal offline host lib, empty-by-default & zero-copyleft locks, and setup/updater scripts
    for req_always in (
        "Contents/Resources/runtime/bin/blacksmith.bsmith",
        "Contents/Resources/updates/bs_masterlist.py",
        "Contents/Resources/updates/masterlist.json",
        "Contents/Resources/wine-setup/bs_setup_wine.py",
        "Contents/Resources/notproton-setup/bs_setup_notproton.py",
    ):
        fp = os.path.join(args.app, req_always)
        if not os.path.isfile(fp):
            errs.append(f"missing required Blacksmith.app payload: {req_always}")

    if glob.glob(os.path.join(args.app, "Contents/Resources/Patrons/*.patron")):
        errs.append("Blacksmith.app must ship empty-by-default (0 pre-installed Patrons)")
    if glob.glob(os.path.join(args.app, "Contents/Resources/Casts/*.bsmith")):
        errs.append("Blacksmith.app must ship empty-by-default (0 pre-installed Casts)")
    if os.path.isdir(os.path.join(args.app, "Contents/Resources/runtime/Shelves")):
        errs.append("Blacksmith.app must ship empty-by-default (0 pre-installed Shelves)")
    if os.path.exists(os.path.join(args.app, "Contents/Resources/runtime/bin/vkd3d")):
        errs.append("Blacksmith.app must not bundle vkd3d binaries")
    if os.path.exists(os.path.join(args.app, "Contents/Resources/BlacksmithWINE.app")):
        errs.append("Blacksmith.app must not bundle LGPL Wine binaries (use on-demand wine-setup)")
    if (
        glob.glob(os.path.join(args.app, "Contents/Resources/**/NotProton.app"), recursive=True)
        or glob.glob(os.path.join(args.app, "Contents/Resources/**/notproton.dylib"), recursive=True)
    ):
        errs.append("Blacksmith.app must not bundle GPL-3.0 NotProton binaries (use on-demand notproton-setup)")

    for pyf in sorted(
        glob.glob(os.path.join(args.app, "Contents/Resources/wine-setup/*.py"))
        + glob.glob(os.path.join(args.app, "Contents/Resources/notproton-setup/*.py"))
        + glob.glob(os.path.join(args.app, "Contents/Resources/updates/*.py"))
    ):
        if "/Users/" in open(pyf, errors="ignore").read():
            errs.append(f"hardcoded /Users/ path leaked in {pyf}")

    for script_rel in (
        "Contents/Resources/wine-setup/bs_setup_wine.py",
        "Contents/Resources/notproton-setup/bs_setup_notproton.py",
        "Contents/Resources/updates/bs_masterlist.py",
    ):
        sc_path = os.path.join(args.app, script_rel)
        if os.path.isfile(sc_path):
            st_res = run_cmd([sys.executable, "-B", sc_path, "--self-test"])
            if st_res.returncode != 0:
                errs.append(f"{script_rel} --self-test failed: {st_res.stderr.strip() or st_res.stdout.strip()}")

    # Enforce zero bundled LGPL Wine patches, packagers, lsteamclient builders, or wineblacksmith drivers
    for forbidden_rel in (
        "Contents/Resources/wine-setup/patches",
        "Contents/Resources/wine-setup/bs_build_lsteamclient.py",
        "Contents/Resources/wine-setup/bs_lsteamclient_patches.py",
        "Contents/Resources/wine-setup/package_blacksmith_wine_app.py",
    ):
        if os.path.exists(os.path.join(args.app, forbidden_rel)):
            errs.append(f"Blacksmith.app must not bundle LGPL Vineyard payload {forbidden_rel}")
    for forbidden_glob in ("**/*.patch", "**/wineblacksmith.*"):
        hits = glob.glob(os.path.join(args.app, "Contents/Resources", forbidden_glob), recursive=True)
        if hits:
            errs.append(f"Blacksmith.app must not bundle LGPL Wine files ({forbidden_glob}): {hits[:3]}")
    for forbidden_repo in ("resources/wine-patches", "resources/bs_build_lsteamclient.py", "resources/bs_lsteamclient_patches.py"):
        if os.path.exists(forbidden_repo):
            errs.append(f"BlacksmithApp repo must not carry LGPL Vineyard files ({forbidden_repo})")

    if args.expect_runtime:
        for req in (
            "Contents/Resources/runtime/bin/bs_shopkeep_runner",
            "Contents/Resources/runtime/bin/bs_forge_ingress.so",
            "Contents/Resources/runtime/bin/blacksmith_vk_icd.bsmith",
            "Contents/Resources/runtime/bin/blacksmith_icd.json",
            "Contents/Resources/runtime/bin/blacksmith_vk_khronos.bsmith",
            "Contents/Resources/runtime/bin/bs_display_seed",
            "Contents/Resources/runtime/steam-tool/run",
        ):
            fp = os.path.join(args.app, req)
            if not os.path.isfile(fp):
                errs.append(f"missing staged runtime payload: {req}")

    # 6. Info.plist UTIs & zero /Users/ path leaks
    plist_path = os.path.join(args.app, "Contents", "Info.plist")
    if not os.path.isfile(plist_path):
        errs.append(f"missing {plist_path}")
    else:
        with open(plist_path, "rb") as f:
            pl = plistlib.load(f)
        ex = {d["UTTypeIdentifier"]: d for d in pl.get("UTExportedTypeDeclarations", [])}
        dt = {d["LSItemContentTypes"][0]: d for d in pl.get("CFBundleDocumentTypes", []) if d.get("LSItemContentTypes")}
        if (
            "com.blacksmith.patron" not in ex
            or "com.apple.package" not in ex["com.blacksmith.patron"].get("UTTypeConformsTo", [])
            or "patron" not in ex["com.blacksmith.patron"].get("UTTypeTagSpecification", {}).get("public.filename-extension", [])
            or dt.get("com.blacksmith.patron", {}).get("LSTypeIsPackage") is not True
        ):
            errs.append("missing or malformed com.blacksmith.patron package UTI")
        if (
            "com.blacksmith.nibble" not in ex
            or "public.zip-archive" not in ex["com.blacksmith.nibble"].get("UTTypeConformsTo", [])
            or "nibble" not in ex["com.blacksmith.nibble"].get("UTTypeTagSpecification", {}).get("public.filename-extension", [])
            or dt.get("com.blacksmith.nibble", {}).get("LSTypeIsPackage") is True
        ):
            errs.append("missing or malformed com.blacksmith.nibble archive UTI")
        if pl.get("CFBundleIconFile") != "AppIcon":
            errs.append("Contents/Info.plist missing CFBundleIconFile=AppIcon")
        errs.extend(verify_plist_version(pl, parse_app_version_header("include/bs_app_version.h")))
        if "/Users/" in open(plist_path).read():
            errs.append("hardcoded /Users/ path leaked in Contents/Info.plist")

    icns_path = os.path.join(args.app, "Contents", "Resources", "AppIcon.icns")
    if not os.path.isfile(icns_path):
        errs.append("missing Contents/Resources/AppIcon.icns")
    else:
        with open(icns_path, "rb") as f:
            if f.read(4) != b"icns":
                errs.append("Contents/Resources/AppIcon.icns does not start with valid 'icns' header")
    for ui_asset in ("blacksmith_icon.png", "blacksmith_wordmark.png", "nibbler_peek.png"):
        ap_png = os.path.join(args.app, "Contents", "Resources", ui_asset)
        if not os.path.isfile(ap_png):
            errs.append(f"missing Contents/Resources/{ui_asset}")
        else:
            with open(ap_png, "rb") as f:
                if f.read(8) != b"\x89PNG\r\n\x1a\n":
                    errs.append(f"Contents/Resources/{ui_asset} is not a valid PNG")
    if os.path.exists("resources/win-passport.mid") or os.path.exists(
        os.path.join(args.app, "Contents", "Resources", "win-passport.mid")
    ):
        errs.append("forbidden copyrighted asset win-passport.mid found in resources or app bundle")
    mod_path = os.path.join(args.app, "Contents", "Resources", "shipyard.mod")
    if not os.path.isfile(mod_path):
        errs.append("missing Contents/Resources/shipyard.mod")
    else:
        with open(mod_path, "rb") as f:
            hdr = f.read(1084)
            if len(hdr) < 1084 or hdr[1080:1084] not in (b"M.K.", b"M!K!", b"FLT4", b"4CHN", b"6CHN", b"8CHN"):
                errs.append("Contents/Resources/shipyard.mod is not a valid ProTracker MOD module")

    steam_dir = os.path.join(args.app, "Contents", "Resources", "runtime", "steam-tool")
    if os.path.isdir(steam_dir):
        for sf in sorted(glob.glob(os.path.join(steam_dir, "*"))):
            if os.path.isfile(sf) and "/Users/" in open(sf, errors="ignore").read():
                errs.append(f"hardcoded /Users/ path leaked in {sf}")

    # 6b. Scan all staged wine-setup scripts, patches & FEX binaries for non-CI /Users/ paths
    wine_setup_dir = os.path.join(args.app, "Contents", "Resources", "wine-setup")
    if os.path.isdir(wine_setup_dir):
        user_path_re = re.compile(rb"/Users/(?!runner/)([A-Za-z0-9._-]+)")
        for root_d, _dirs, files in os.walk(wine_setup_dir):
            for fn in sorted(files):
                fp = os.path.join(root_d, fn)
                with open(fp, "rb") as f:
                    data = f.read()
                m = user_path_re.search(data)
                if m:
                    errs.append(
                        f"hardcoded local /Users/ path leaked in staged wine-setup file: "
                        f"{os.path.relpath(fp, args.app)}"
                    )
                if fn in ("libwow64fex.dll", "libarm64ecfex.dll") and b"GuestWindow" not in data:
                    errs.append(
                        f"staged FEX binary {fn} is missing Blacksmith GuestWindow patches"
                    )

    sdk_stage_dir = os.path.join(args.app, "Contents", "Resources", "SDK")
    if os.path.isdir(sdk_stage_dir):
        for req_sdk in (
            "share/blacksmith-sdk.mk",
            "share/p_plugin_entry.exp",
            "lib/blacksmith.bsmith",
            "lib/pkgconfig/blacksmith-sdk.pc",
        ):
            fp = os.path.join(sdk_stage_dir, req_sdk)
            if not os.path.isfile(fp):
                errs.append(f"missing staged SDK file: Contents/Resources/SDK/{req_sdk}")
        for text_sdk in ("share/blacksmith-sdk.mk", "lib/pkgconfig/blacksmith-sdk.pc"):
            fp = os.path.join(sdk_stage_dir, text_sdk)
            if os.path.isfile(fp) and "/Users/" in open(fp, errors="ignore").read():
                errs.append(f"hardcoded /Users/ path leaked in Contents/Resources/SDK/{text_sdk}")

    # 7. Masterlist & App Source Manifest parity (via single-owner SDK bs-source-audit)
    src_audit = os.path.join(args.sdk, "bin", "bs-source-audit")
    app_ver = parse_app_version_header("include/bs_app_version.h").get("BS_APP_VER_STRING", "")
    if os.path.isfile("masterlist.json") or os.path.isfile("blacksmith-source.json"):
        if not os.path.isfile(src_audit):
            errs.append(f"missing SDK validator {src_audit} (reinstall SDK with make install-sdk)")
        else:
            ml_res = run_cmd([
                sys.executable, src_audit,
                "--masterlist", "masterlist.json",
                "--source", "blacksmith-source.json",
                "--version-header", os.path.join(args.sdk, "include", "bs_abi_version.h"),
                "--expected-app-ver", app_ver,
            ])
            if ml_res.returncode != 0:
                errs.append(f"masterlist/source audit failed: {ml_res.stderr.strip() or ml_res.stdout.strip()}")

    # 8. Deep strict Apple codesign on Blacksmith.app
    cs_app = run_cmd(["codesign", "--verify", "--deep", "--strict", args.app])
    if cs_app.returncode != 0:
        errs.append(f"codesign --verify --deep --strict failed on {args.app}: {cs_app.stderr.strip()}")

    if errs:
        sys.exit("[FAIL] BlacksmithApp audit failed:\n  " + "\n  ".join(errs))

    print(
        f"[PASS] BlacksmithApp audit clean (Swift UI, 0 .m/.mm, 0 mutable globals, "
        f"strict @rpath/blacksmith.bsmith linkage, {len(bsmith_files)} signed .bsmith MH_DYLIB(s), "
        f".patron/.nibble UTIs OK, 0 /Users/ leaks, codesign --verify --deep --strict OK)"
    )


if __name__ == "__main__":
    main()
