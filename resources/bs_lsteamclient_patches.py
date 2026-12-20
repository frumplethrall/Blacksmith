#!/usr/bin/env python3
"""Pinned Proton/NotProton lsteamclient manifest and BlacksmithWINE guest_window patches.

Contains zero Valve SDK headers or NotProton code—only pinned upstream commit
digests and fail-closed exact anchor patches that route 32-bit WoW64 pointers
through ntdll.so's __wine_guest_ptr / __wine_guest_u64_ptr (0x8000000000 window).
"""
from __future__ import annotations

from pathlib import Path

PROTON_COMMIT = "164e0ccd2ea2b1ec2e5d08dc97f65b184c2539ca"
PROTON_DIGEST = "b286df1df46a70d9e2cc674676afcc6e08b1a56ce472e5add0932b86940657bf"
NOTPROTON_COMMIT = "674c94f10c202cd71a745417fd2cd0cf9003f78c"

NOTPROTON_FILES: tuple[tuple[str, str], ...] = (
    ("steamclient_main.c", "9c0762a90c3d32abf1a1f953da913913618acb138cabf1f4bca8628a0d3d4ab0"),
    ("unix_steam_input_manual.cpp", "3f9e3390a9c4b060a367a312d61f84fc3690141ef34811484b3c21481d7583a7"),
    ("unixlib.cpp", "06b20682ed6427b0d8c32c7106715e25c8ced1dc72361ab15ea257696aceac0f"),
    ("serialized005.patch", "16c63abe0c96d2292c6050d28195f56068cc5c241444ac89b3d4be2f6c08ef65"),
    ("steamworks_sdk_165x/isteamnetworkingsocketsserialized.h",
     "71f2ed5be9cac309e4b7ad6b8dee3864f520768098eb69dab9f9eec78f6cacd8"),
)

# Each entry: (relative_path, old_anchor, new_code, expected_occurrences)
GUEST_WINDOW_PATCHES: tuple[tuple[str, str, str, int], ...] = (
    # Patch 1a: include wine/guest_window.h in steamclient_structs.h
    (
        "steamclient_structs.h",
        "#include <windef.h>\n#include <winbase.h>\n",
        "#include <windef.h>\n#include <winbase.h>\n"
        "#if defined(WINE_UNIX_LIB)\n"
        "#ifdef __cplusplus\n"
        "extern \"C\" {\n"
        "#endif\n"
        "#include \"wine/guest_window.h\"\n"
        "#ifdef __cplusplus\n"
        "}\n"
        "#endif\n"
        "#endif\n",
        1,
    ),
    # Patch 1b: route ptr32<T> through ntdll.so!__wine_guest_ptr
    (
        "steamclient_structs.h",
        "    struct ptr32& operator=( const Type ptr )\n"
        "    {\n"
        "        assert( (UINT64)ptr == (UINT_PTR)ptr );\n"
        "        this->value = (UINT_PTR)ptr;\n"
        "        return *this;\n"
        "    }\n"
        "    operator Type() const\n"
        "    {\n"
        "        return (Type)(UINT_PTR)this->value;\n"
        "    }\n",
        "    struct ptr32& operator=( const Type ptr )\n"
        "    {\n"
        "#if defined(WINE_UNIX_LIB)\n"
        "        UINT_PTR raw = (UINT_PTR)ptr;\n"
        "        if (raw >= (UINT_PTR)WINE_GUEST_WINDOW_BASE &&\n"
        "            raw < (UINT_PTR)WINE_GUEST_WINDOW_BASE + 0x100000000ULL)\n"
        "            raw -= (UINT_PTR)WINE_GUEST_WINDOW_BASE;\n"
        "        assert( raw <= 0xffffffffULL );\n"
        "        this->value = (uint32_t)raw;\n"
        "#else\n"
        "        assert( (UINT64)ptr == (UINT_PTR)ptr );\n"
        "        this->value = (UINT_PTR)ptr;\n"
        "#endif\n"
        "        return *this;\n"
        "    }\n"
        "    operator Type() const\n"
        "    {\n"
        "#if defined(WINE_UNIX_LIB)\n"
        "        return (Type)__wine_guest_ptr( this->value );\n"
        "#else\n"
        "        return (Type)(UINT_PTR)this->value;\n"
        "#endif\n"
        "    }\n",
        1,
    ),
    # Patch 2: translate raw pointer union w_request->details via __wine_guest_u64_ptr
    (
        "unix_steam_matchmaking_manual.cpp",
        "    if (w_request && w_request->details)\n"
        "    {\n"
        "        /* request->details is array of the latest gameserveritem_t version but so far the newer structures only\n"
        "         * have added fields in the end. */\n"
        "        memset( &w_request->details[params->iServer], 0, sizeof(w_request->details[params->iServer]) );\n"
        "        memcpy( &w_request->details[params->iServer], item, sizeof(*item) );\n"
        "    }\n",
        "    gameserveritem_t_165 *details = w_request\n"
        "        ? (gameserveritem_t_165 *)__wine_guest_u64_ptr( (UINT_PTR)w_request->details )\n"
        "        : nullptr;\n"
        "    if (details)\n"
        "    {\n"
        "        /* request->details is array of the latest gameserveritem_t version but so far the newer structures only\n"
        "         * have added fields in the end. */\n"
        "        memset( &details[params->iServer], 0, sizeof(details[params->iServer]) );\n"
        "        memcpy( &details[params->iServer], item, sizeof(*item) );\n"
        "    }\n",
        1,
    ),
    # Patch 3: translate WoW64 String config values and 32-bit callback slots
    (
        "unix_steam_networking_manual.cpp",
        "        convert_SteamNetworkingConfigValue_t_array( const SteamNetworkingConfigValue_t *options, int count )\n"
        "            : converted_options((SteamNetworkingConfigValue_t *)options), converted(false)\n"
        "        {\n"
        "            void **wrap_callback_ptr;\n"
        "            void *u_fn;\n"
        "            int i;\n"
        "\n"
        "            if (!options || !count) return;\n"
        "\n"
        "            for (i = 0; i < count; ++i)\n"
        "            {\n"
        "                TRACE( \"option eValue %d, type %d, value %s.\\n\", options[i].m_eValue, options[i].m_eDataType, wine_dbgstr_longlong(*(int64_t *)&options[i].m_val) );\n"
        "                if (converted) converted_options[i] = options[i];\n"
        "                if ((u_fn = wrap_callback_cdecl<153>( options[i].m_eValue, &wrap_callback_ptr)))\n"
        "                {\n"
        "                    *wrap_callback_ptr = *(void **)&options[i].m_val;\n"
        "                    if (!converted)\n"
        "                    {\n"
        "                        converted_options = (SteamNetworkingConfigValue_t *)malloc( sizeof(*converted_options) * count );\n"
        "                        converted = true;\n"
        "                        memcpy( converted_options, options, (i + 1) * sizeof(*converted_options) );\n"
        "                    }\n"
        "                    *(void **)&converted_options[i].m_val = u_fn;\n"
        "                }\n"
        "            }\n"
        "        }\n",
        "        convert_SteamNetworkingConfigValue_t_array( const SteamNetworkingConfigValue_t *options, int count, bool wow64 = false )\n"
        "            : converted_options((SteamNetworkingConfigValue_t *)options), converted(false)\n"
        "        {\n"
        "            void **wrap_callback_ptr;\n"
        "            void *u_fn;\n"
        "            int i;\n"
        "\n"
        "            if (!options || !count) return;\n"
        "\n"
        "            for (i = 0; i < count; ++i)\n"
        "            {\n"
        "                TRACE( \"option eValue %d, type %d, value %s.\\n\", options[i].m_eValue, options[i].m_eDataType, wine_dbgstr_longlong(*(int64_t *)&options[i].m_val) );\n"
        "                if (converted) converted_options[i] = options[i];\n"
        "                if ((u_fn = wrap_callback_cdecl<153>( options[i].m_eValue, &wrap_callback_ptr)))\n"
        "                {\n"
        "                    if (wow64)\n"
        "                    {\n"
        "                        uint32_t gfn = 0;\n"
        "                        memcpy( &gfn, &options[i].m_val, sizeof(gfn) );\n"
        "                        *wrap_callback_ptr = (void *)(UINT_PTR)gfn;\n"
        "                    }\n"
        "                    else\n"
        "                    {\n"
        "                        *wrap_callback_ptr = *(void **)&options[i].m_val;\n"
        "                    }\n"
        "                    if (!converted)\n"
        "                    {\n"
        "                        converted_options = (SteamNetworkingConfigValue_t *)malloc( sizeof(*converted_options) * count );\n"
        "                        converted = true;\n"
        "                        memcpy( converted_options, options, (i + 1) * sizeof(*converted_options) );\n"
        "                    }\n"
        "                    *(void **)&converted_options[i].m_val = u_fn;\n"
        "                }\n"
        "                else if (wow64 && options[i].m_eDataType == 4 /* k_ESteamNetworkingConfig_String */)\n"
        "                {\n"
        "                    uint32_t gstr = 0;\n"
        "                    const char *hstr;\n"
        "                    memcpy( &gstr, &options[i].m_val, sizeof(gstr) );\n"
        "                    hstr = (const char *)__wine_guest_ptr( gstr );\n"
        "                    if (!converted)\n"
        "                    {\n"
        "                        converted_options = (SteamNetworkingConfigValue_t *)malloc( sizeof(*converted_options) * count );\n"
        "                        converted = true;\n"
        "                        memcpy( converted_options, options, (i + 1) * sizeof(*converted_options) );\n"
        "                    }\n"
        "                    memcpy( &converted_options[i].m_val, &hstr, sizeof(hstr) );\n"
        "                }\n"
        "            }\n"
        "        }\n",
        1,
    ),
    # Patch 4a: pass wow64 flag into convert_SteamNetworkingConfigValue_t_array
    (
        "unix_steam_networking_manual.cpp",
        "    convert_SteamNetworkingConfigValue_t_array conv( params->pOptions, params->nOptions );\n",
        "    convert_SteamNetworkingConfigValue_t_array conv( params->pOptions, params->nOptions, wow64 );\n",
        8,
    ),
    # Patch 4b: read 32-bit callback pointer slot in SetConfigValue under WoW64
    (
        "unix_steam_networking_manual.cpp",
        "        if (!*(void **)(const void *)params->pArg) u_fn = NULL;\n"
        "        params->_ret = iface->SetConfigValue( params->eValue, params->eScopeType,\n"
        "                                              params->scopeObj, params->eDataType, &u_fn );\n"
        "        if (params->_ret) *w_callback_ptr = *(void **)(const void *)params->pArg;\n",
        "        void *guest_cb = wow64 ? (void *)(UINT_PTR)*(const uint32_t *)(const void *)params->pArg\n"
        "                               : *(void **)(const void *)params->pArg;\n"
        "        if (!guest_cb) u_fn = NULL;\n"
        "        params->_ret = iface->SetConfigValue( params->eValue, params->eScopeType,\n"
        "                                              params->scopeObj, params->eDataType, &u_fn );\n"
        "        if (params->_ret) *w_callback_ptr = guest_cb;\n",
        2,
    ),
)


def apply_guest_window_patches(src_dir: Path) -> None:
    for rel, old, new, count in GUEST_WINDOW_PATCHES:
        path = src_dir / rel
        text = path.read_text(encoding="utf-8")
        hits = text.count(old)
        if hits != count:
            raise RuntimeError(
                f"lsteamclient patch anchor mismatch in {rel}: expected {count}, found {hits}"
            )
        path.write_text(text.replace(old, new, count), encoding="utf-8")
