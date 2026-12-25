/*
 * BlacksmithApp/include/bs_app_version.h
 * Header-only pure-C23 single source of truth for BlacksmithApp's 4-part version
 * (M.A.F.P) and Apple Info.plist projection (docs/VERSIONING.md).
 *
 *   - CFBundleShortVersionString = M.A.F ("0.1.10")
 *   - CFBundleVersion            = P     ("0")
 *   - BSFullVersion              = M.A.F.P ("0.1.10.0")
 *
 * ZERO functions, ZERO static inline, ZERO mutable globals.
 */
#ifndef BS_APP_VERSION_H
#define BS_APP_VERSION_H

#define BS_APP_VER_MATURITY    0u
#define BS_APP_VER_ABI         1u
#define BS_APP_VER_FEATURE     10u
#define BS_APP_VER_FIX         0u
#define BS_APP_VER_STRING      "0.1.10.0"

#define BS_APP_PLIST_SHORT_VER "0.1.10"
#define BS_APP_PLIST_BUILD_VER "0"

#endif /* BS_APP_VERSION_H */
