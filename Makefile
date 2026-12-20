# BlacksmithApp/Makefile
# Standalone macOS Blacksmith.app & DMG build strictly against a compiled
# Blacksmith SDK (`blacksmith.bsmith`) and optional pre-compiled runtime dist.
# ZERO Blacksmith source access, ZERO static `.a` linkage, ZERO `.bsmith` rebuilds.

BLACKSMITH_SDK         ?= $(HOME)/Library/Application Support/Blacksmith/SDK
BLACKSMITH_RUNTIME_DIR ?=
PATRONS_STAGE_DIR      ?=
WINE_APP_BUNDLE        ?= ../BlacksmithWINE.app
WINE_PATCHES_DIR       ?= resources/wine-patches
FEX_STAGE_DIR          ?= resources/fex
RELEASE_DIR            ?= $(abspath $(CURDIR)/..)/Release Build

_BS_SP                 := $(subst ,, )
_BS_SDK_MK             := $(subst $(_BS_SP),\$(_BS_SP),$(BLACKSMITH_SDK))/share/blacksmith-sdk.mk

ifneq ($(MAKECMDGOALS),clean)
ifeq ($(shell test -f "$(BLACKSMITH_SDK)/share/blacksmith-sdk.mk" && echo ok),)
$(error Missing Blacksmith SDK at $(BLACKSMITH_SDK) — install Blacksmith SDK into ~/Library/Application Support/Blacksmith/SDK or pass BLACKSMITH_SDK=/path/to/sdk)
endif
include $(_BS_SDK_MK)
endif

SWIFTC := swiftc
BUILD  := build
OBJ    := $(BUILD)/obj
TBIN   := $(BUILD)/tests

APP_VER_STR     := $(shell awk '$$2=="BS_APP_VER_STRING"{print $$3}' include/bs_app_version.h | tr -d '"')
APP_PLIST_SHORT := $(shell awk '$$2=="BS_APP_PLIST_SHORT_VER"{print $$3}' include/bs_app_version.h | tr -d '"')
APP_PLIST_BUILD := $(shell awk '$$2=="BS_APP_PLIST_BUILD_VER"{print $$3}' include/bs_app_version.h | tr -d '"')

APP_BUNDLE    := $(BUILD)/Blacksmith.app
APP_BIN       := $(APP_BUNDLE)/Contents/MacOS/Blacksmith
DIST_DIR      := $(BUILD)/dist
DIST_DMG      := $(DIST_DIR)/Blacksmith-macOS-arm64.dmg
DIST_THIN_DMG := $(DIST_DIR)/Blacksmith-thin-macOS-arm64.dmg

INC_APP        := -Iinclude -I"$(BS_SDK_INCDIR)"
CFLAGS_APP     := -arch arm64 -O2 -std=c23 -fno-builtin -Wall -Wextra -Werror -MMD -MP $(INC_APP)
CFLAGS_TEST    := -arch arm64 -O2 -std=c23 -fno-builtin -Wall -Wextra -Werror $(INC_APP)
SWIFTFLAGS_APP := -O -parse-as-library -warnings-as-errors -target arm64-apple-macos26.0 \
                  -Xcc -fmodule-map-file=src/module.modulemap -Iinclude -Isrc -I"$(BS_SDK_INCDIR)"
FW_APP         := -framework AppKit -framework AVFAudio -framework Foundation -framework SwiftUI -framework UniformTypeIdentifiers
APP_RPATHS     := -Wl,-rpath,@executable_path/../Resources/runtime/bin

APP_C_SRCS     := src/bs_app_config.c src/bs_app_vdf.c src/bs_app_layers.c src/bs_app_installer.c src/bs_app_patrons.c \
                  src/bs_app_runtime.c src/bs_app_selftest.c src/bs_app_selftest_io.c src/bs_app_diagnostics.c src/bs_app_dev.c src/bs_app_updates.c
APP_C_OBJS     := $(patsubst src/%.c,$(OBJ)/app_%.o,$(APP_C_SRCS))
APP_SWIFT_SRCS := src/bs_app_main.swift src/bs_app_theme.swift src/bs_app_model.swift \
                  src/bs_app_config_model.swift src/bs_app_model_layers.swift src/bs_app_selftest.swift src/bs_app_selftest_ui.swift src/bs_app_hotkeys_view.swift \
                  src/bs_app_updates_ui.swift \
                  src/bs_app_tabs_core.swift src/bs_app_tabs_tools.swift \
                  src/bs_app_temper_view.swift src/bs_app_tab_dev.swift src/bs_app_tab_config.swift src/bs_app_modals.swift
APP_MAIN_OBJ   := $(OBJ)/app_bs_app_main.o

.PHONY: all app audit test release dist-thin dist clean

all: app

app: $(APP_BIN)

$(BUILD) $(OBJ) $(TBIN):
	@mkdir -p $@

$(OBJ)/app_%.o: src/%.c | $(OBJ)
	$(BS_CC) $(CFLAGS_APP) -c $< -o $@

$(APP_MAIN_OBJ): $(APP_SWIFT_SRCS) src/module.modulemap src/bs_app_swift_bridge.h include/bs_app_version.h include/bs_app_config.h include/bs_app_installer.h include/bs_app_layers.h include/bs_app_patrons.h include/bs_app_runtime.h include/bs_app_selftest.h include/bs_app_diagnostics.h include/bs_app_dev.h include/bs_app_updates.h | $(OBJ)
	$(SWIFTC) $(SWIFTFLAGS_APP) -whole-module-optimization -module-name BsAppMain -c $(APP_SWIFT_SRCS) -o $@ && touch $@

$(APP_BIN): $(APP_MAIN_OBJ) $(APP_C_OBJS) $(BS_SDK_HOST_LIB_MK) include/bs_app_version.h resources/Info.plist resources/patrons.conf resources/AppIcon.icns resources/blacksmith_icon.png resources/blacksmith_wordmark.png resources/nibbler_peek.png resources/win-passport.mid resources/bs_setup_wine.py resources/bs_build_lsteamclient.py resources/bs_lsteamclient_patches.py resources/bs_setup_notproton.py resources/bs_masterlist.py masterlist.json resources/FEX_MIT_LICENSE.txt $(wildcard $(WINE_PATCHES_DIR)/wine-series.txt $(WINE_PATCHES_DIR)/package_blacksmith_wine_app.py $(WINE_PATCHES_DIR)/*.patch $(FEX_STAGE_DIR)/* $(FEX_STAGE_DIR)/*/*) | $(BUILD)
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(APP_BUNDLE)/Contents/MacOS" \
	          "$(APP_BUNDLE)/Contents/Resources/Patrons" \
	          "$(APP_BUNDLE)/Contents/Resources/Casts" \
	          "$(APP_BUNDLE)/Contents/Resources/runtime/bin" \
	          "$(APP_BUNDLE)/Contents/Resources/updates" \
	          "$(APP_BUNDLE)/Contents/Resources/licenses"
	$(BS_CC) -arch arm64 $(APP_MAIN_OBJ) $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" $(APP_RPATHS) $(FW_APP) -o "$(APP_BIN)"
	cp resources/Info.plist "$(APP_BUNDLE)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(APP_PLIST_SHORT)" "$(APP_BUNDLE)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(APP_PLIST_BUILD)" "$(APP_BUNDLE)/Contents/Info.plist"
	@/usr/libexec/PlistBuddy -c "Set :BSFullVersion $(APP_VER_STR)" "$(APP_BUNDLE)/Contents/Info.plist" 2>/dev/null || \
		/usr/libexec/PlistBuddy -c "Add :BSFullVersion string $(APP_VER_STR)" "$(APP_BUNDLE)/Contents/Info.plist"
	cp resources/patrons.conf "$(APP_BUNDLE)/Contents/Resources/patrons.conf"
	cp resources/AppIcon.icns "$(APP_BUNDLE)/Contents/Resources/AppIcon.icns"
	cp resources/blacksmith_icon.png "$(APP_BUNDLE)/Contents/Resources/blacksmith_icon.png"
	cp resources/blacksmith_wordmark.png "$(APP_BUNDLE)/Contents/Resources/blacksmith_wordmark.png"
	cp resources/nibbler_peek.png "$(APP_BUNDLE)/Contents/Resources/nibbler_peek.png"
	cp resources/win-passport.mid "$(APP_BUNDLE)/Contents/Resources/win-passport.mid"
	cp "$(BS_SDK_HOST_LIB)" "$(APP_BUNDLE)/Contents/Resources/runtime/bin/blacksmith.bsmith"
	cp resources/bs_masterlist.py "$(APP_BUNDLE)/Contents/Resources/updates/bs_masterlist.py"
	chmod +x "$(APP_BUNDLE)/Contents/Resources/updates/bs_masterlist.py"
	cp masterlist.json "$(APP_BUNDLE)/Contents/Resources/updates/masterlist.json"
	@if [ -n "$(BLACKSMITH_RUNTIME_DIR)" ] && [ -d "$(BLACKSMITH_RUNTIME_DIR)/bin" ]; then \
		cp -R "$(BLACKSMITH_RUNTIME_DIR)/bin/." "$(APP_BUNDLE)/Contents/Resources/runtime/bin/"; \
		rm -rf "$(APP_BUNDLE)/Contents/Resources/runtime/bin/vkd3d"; \
		[ -d "$(BLACKSMITH_RUNTIME_DIR)/steam-tool" ] && mkdir -p "$(APP_BUNDLE)/Contents/Resources/runtime/steam-tool" && cp -R "$(BLACKSMITH_RUNTIME_DIR)/steam-tool/." "$(APP_BUNDLE)/Contents/Resources/runtime/steam-tool/" || true; \
		[ -f "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_shopkeep_runner" ] && chmod +x "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_shopkeep_runner" || true; \
		[ -f "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_display_seed" ] && chmod +x "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_display_seed" || true; \
		[ -f "$(APP_BUNDLE)/Contents/Resources/runtime/steam-tool/run" ] && chmod +x "$(APP_BUNDLE)/Contents/Resources/runtime/steam-tool/run" || true; \
	fi
	@mkdir -p "$(APP_BUNDLE)/Contents/Resources/wine-setup/patches" "$(APP_BUNDLE)/Contents/Resources/wine-setup/fex" "$(APP_BUNDLE)/Contents/Resources/notproton-setup"
	@cp resources/bs_setup_wine.py "$(APP_BUNDLE)/Contents/Resources/wine-setup/bs_setup_wine.py"
	@chmod +x "$(APP_BUNDLE)/Contents/Resources/wine-setup/bs_setup_wine.py"
	@cp resources/bs_build_lsteamclient.py "$(APP_BUNDLE)/Contents/Resources/wine-setup/bs_build_lsteamclient.py"
	@chmod +x "$(APP_BUNDLE)/Contents/Resources/wine-setup/bs_build_lsteamclient.py"
	@cp resources/bs_lsteamclient_patches.py "$(APP_BUNDLE)/Contents/Resources/wine-setup/bs_lsteamclient_patches.py"
	@cp resources/bs_setup_notproton.py "$(APP_BUNDLE)/Contents/Resources/notproton-setup/bs_setup_notproton.py"
	@chmod +x "$(APP_BUNDLE)/Contents/Resources/notproton-setup/bs_setup_notproton.py"
	@cp resources/FEX_MIT_LICENSE.txt "$(APP_BUNDLE)/Contents/Resources/licenses/FEX_MIT_LICENSE.txt"
	@if [ -f "$(WINE_PATCHES_DIR)/wine-series.txt" ]; then \
		cp "$(WINE_PATCHES_DIR)/wine-series.txt" "$(APP_BUNDLE)/Contents/Resources/wine-setup/patches/wine-series.txt"; \
		while IFS= read -r pf; do \
			[ -n "$$pf" ] && [ -f "$(WINE_PATCHES_DIR)/$$pf" ] && cp "$(WINE_PATCHES_DIR)/$$pf" "$(APP_BUNDLE)/Contents/Resources/wine-setup/patches/$$pf"; \
		done < "$(WINE_PATCHES_DIR)/wine-series.txt"; \
	fi
	@if [ -f "$(WINE_PATCHES_DIR)/package_blacksmith_wine_app.py" ]; then \
		sed -E 's|Path\("/Users/[^"]*"\)|Path(".")|g' "$(WINE_PATCHES_DIR)/package_blacksmith_wine_app.py" \
			> "$(APP_BUNDLE)/Contents/Resources/wine-setup/package_blacksmith_wine_app.py"; \
		chmod +x "$(APP_BUNDLE)/Contents/Resources/wine-setup/package_blacksmith_wine_app.py"; \
	fi
	@if [ -d "$(FEX_STAGE_DIR)" ]; then \
		for f in libwow64fex.so libarm64ecfex.so libwow64fex.dll libarm64ecfex.dll; do \
			if [ -f "$(FEX_STAGE_DIR)/$$f" ]; then \
				cp "$(FEX_STAGE_DIR)/$$f" "$(APP_BUNDLE)/Contents/Resources/wine-setup/fex/$$f"; \
			elif [ -f "$(FEX_STAGE_DIR)/aarch64-unix/$$f" ]; then \
				cp "$(FEX_STAGE_DIR)/aarch64-unix/$$f" "$(APP_BUNDLE)/Contents/Resources/wine-setup/fex/$$f"; \
			elif [ -f "$(FEX_STAGE_DIR)/aarch64-windows/$$f" ]; then \
				cp "$(FEX_STAGE_DIR)/aarch64-windows/$$f" "$(APP_BUNDLE)/Contents/Resources/wine-setup/fex/$$f"; \
			fi; \
		done; \
	fi
	@printf 'Blacksmith %s (BlacksmithApp %s, Metal 4 Vulkan 1.4 Smelter AIR Runtime)\nBundles MIT-licensed FEX-Emu 2611.1 (see FEX_MIT_LICENSE.txt) and Wine 11.23 patch series.\nUpstream Wine 11.23 (LGPL-2.1) and NotProton (GPL-3.0) are downloaded unmodified on user setup (zero Wine or NotProton binaries bundled).\n' "$(BS_SDK_VERSION)" "$(APP_VER_STR)" > "$(APP_BUNDLE)/Contents/Resources/licenses/NOTICE.txt"
	@for pb in "$(APP_BUNDLE)/Contents/Resources/Patrons/"*.patron; do \
		[ -d "$$pb" ] && codesign --force --sign - "$$pb" >/dev/null 2>&1 || true; \
	done
	@find "$(APP_BUNDLE)/Contents/Resources" -type f \( -name '*.bsmith' -o -name '*.so' \) -exec codesign --force --sign - {} + >/dev/null 2>&1 || true
	@for exe in "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_shopkeep_runner" "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_display_seed"; do \
		[ -f "$$exe" ] && codesign --force --sign - "$$exe" >/dev/null 2>&1 || true; \
	done
	@codesign --force --deep --sign - "$(APP_BUNDLE)" >/dev/null 2>&1

audit: app
	@python3 scripts/audit_app.py --self-test
	@python3 scripts/audit_app.py --sdk "$(BLACKSMITH_SDK)" --app "$(APP_BUNDLE)" $(if $(wildcard $(BLACKSMITH_RUNTIME_DIR)/bin/bs_shopkeep_runner),--expect-runtime,)

test: audit | $(TBIN)
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_config.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_config
	$(TBIN)/test_bs_app_config
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_installer.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_installer
	$(TBIN)/test_bs_app_installer $(CURDIR)
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_layers.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_layers
	$(TBIN)/test_bs_app_layers
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_patrons.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_patrons
	$(TBIN)/test_bs_app_patrons
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_runtime.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_runtime
	$(TBIN)/test_bs_app_runtime
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_selftest.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_selftest
	$(TBIN)/test_bs_app_selftest
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_diagnostics.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_diagnostics
	$(TBIN)/test_bs_app_diagnostics
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_dev.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_dev
	$(TBIN)/test_bs_app_dev "$(BLACKSMITH_SDK)"
	$(BS_CC) $(CFLAGS_TEST) tests/test_bs_app_updates.c $(APP_C_OBJS) "$(BS_SDK_HOST_LIB)" "-Wl,-rpath,$(BS_SDK_LIBDIR_ABS)" -o $(TBIN)/test_bs_app_updates
	$(TBIN)/test_bs_app_updates $(CURDIR)

release: audit
	@mkdir -p "$(RELEASE_DIR)/BlacksmithApp"
	@rm -rf "$(RELEASE_DIR)/BlacksmithApp/Blacksmith.app"
	@cp -cR "$(APP_BUNDLE)" "$(RELEASE_DIR)/BlacksmithApp/Blacksmith.app" 2>/dev/null || cp -R "$(APP_BUNDLE)" "$(RELEASE_DIR)/BlacksmithApp/Blacksmith.app"
	@codesign --verify --deep --strict "$(RELEASE_DIR)/BlacksmithApp/Blacksmith.app" || { echo "[FAIL] codesign verify failed on released Blacksmith.app"; exit 1; }
	@echo "[OK] Staged Blacksmith.app release -> $(RELEASE_DIR)/BlacksmithApp/Blacksmith.app"

dist-thin: audit
	@rm -rf "$(DIST_DIR)/stage-thin" "$(DIST_THIN_DMG)" "$(DIST_THIN_DMG).sha256" "$(BUILD)/release"
	@mkdir -p "$(DIST_DIR)/stage-thin" "$(BUILD)/release"
	@cp -cR "$(APP_BUNDLE)" "$(DIST_DIR)/stage-thin/Blacksmith.app" 2>/dev/null || cp -R "$(APP_BUNDLE)" "$(DIST_DIR)/stage-thin/Blacksmith.app"
	@ln -s /Applications "$(DIST_DIR)/stage-thin/Applications"
	@hdiutil create -volname "Blacksmith" -srcfolder "$(DIST_DIR)/stage-thin" -ov -format UDZO "$(DIST_THIN_DMG)" >/dev/null
	@shasum -a 256 "$(DIST_THIN_DMG)" > "$(DIST_THIN_DMG).sha256"
	@rm -rf "$(DIST_DIR)/stage-thin"
	@cp -f "$(DIST_THIN_DMG)" "$(DIST_THIN_DMG).sha256" "$(BUILD)/release/"
	@python3 "$(BS_SDK_SOURCE_AUDIT)" --stamp-release \
		--source blacksmith-source.json \
		--out "$(BUILD)/release/blacksmith-source.json" \
		--tag "v$(APP_VER_STR)" \
		--version "$(APP_VER_STR)" \
		--asset "dmg=$(BUILD)/release/Blacksmith-thin-macOS-arm64.dmg"
	@mkdir -p "$(RELEASE_DIR)/BlacksmithApp"
	@cp -f "$(BUILD)/release/Blacksmith-thin-macOS-arm64.dmg" "$(BUILD)/release/Blacksmith-thin-macOS-arm64.dmg.sha256" "$(BUILD)/release/blacksmith-source.json" "$(RELEASE_DIR)/BlacksmithApp/"
	@echo "Built thin distributable DMG: $(DIST_THIN_DMG) ($$(du -h "$(DIST_THIN_DMG)" | awk '{print $$1}')) -> $(BUILD)/release/ & $(RELEASE_DIR)/BlacksmithApp/"

dist: audit
	@if [ ! -f "$(APP_BUNDLE)/Contents/Resources/runtime/bin/bs_forge_ingress.so" ]; then \
		echo "[FAIL] dist: missing pre-compiled Blacksmith runtime (pass BLACKSMITH_RUNTIME_DIR=/path/to/runtime)"; exit 1; \
	fi
	@if [ ! -d "$(WINE_APP_BUNDLE)/Contents/SharedSupport/CrossOver/lib/wine" ]; then \
		echo "[FAIL] dist: missing BlacksmithWINE.app at $(WINE_APP_BUNDLE)"; exit 1; \
	fi
	@rm -rf "$(DIST_DIR)/stage" "$(DIST_DMG)" "$(DIST_DMG).sha256"
	@mkdir -p "$(DIST_DIR)/stage"
	@cp -cR "$(APP_BUNDLE)" "$(DIST_DIR)/stage/Blacksmith.app" 2>/dev/null || cp -R "$(APP_BUNDLE)" "$(DIST_DIR)/stage/Blacksmith.app"
	@cp -cR "$(WINE_APP_BUNDLE)" "$(DIST_DIR)/stage/Blacksmith.app/Contents/Resources/BlacksmithWINE.app" 2>/dev/null || cp -R "$(WINE_APP_BUNDLE)" "$(DIST_DIR)/stage/Blacksmith.app/Contents/Resources/BlacksmithWINE.app"
	@RT_BIN="$(APP_BUNDLE)/Contents/Resources/runtime/bin"; \
	STAGED_WINE="$(DIST_DIR)/stage/Blacksmith.app/Contents/Resources/BlacksmithWINE.app/Contents/SharedSupport/CrossOver/lib/wine"; \
	rm -f "$$STAGED_WINE/aarch64-unix/bs_forge_ingress.so" "$$STAGED_WINE/aarch64-unix/libblacksmith_host.dylib" "$$STAGED_WINE/aarch64-unix/blacksmith.bsmith" "$$STAGED_WINE/aarch64-unix/wineblacksmith.so"; \
	cp "$$RT_BIN/bs_forge_ingress.so" "$$STAGED_WINE/aarch64-unix/bs_forge_ingress.so"; \
	cp "$$RT_BIN/blacksmith.bsmith" "$$STAGED_WINE/aarch64-unix/blacksmith.bsmith"; \
	cp "$$RT_BIN/drv/aarch64-unix/wineblacksmith.so" "$$STAGED_WINE/aarch64-unix/wineblacksmith.so"; \
	cp "$$RT_BIN/drv/aarch64-windows/wineblacksmith.drv" "$$STAGED_WINE/aarch64-windows/wineblacksmith.drv"; \
	cp "$$RT_BIN/drv/i386-windows/wineblacksmith.drv" "$$STAGED_WINE/i386-windows/wineblacksmith.drv"; \
	if [ -d "$$RT_BIN/arm64ec" ]; then cp "$$RT_BIN/arm64ec/"* "$$STAGED_WINE/aarch64-windows/"; fi; \
	if [ -d "$$RT_BIN/i386" ]; then cp "$$RT_BIN/i386/"* "$$STAGED_WINE/i386-windows/"; fi
	@codesign --force --sign - "$(DIST_DIR)/stage/Blacksmith.app" >/dev/null 2>&1
	@ln -s /Applications "$(DIST_DIR)/stage/Applications"
	@hdiutil create -volname "Blacksmith" -srcfolder "$(DIST_DIR)/stage" -ov -format UDZO "$(DIST_DMG)" >/dev/null
	@shasum -a 256 "$(DIST_DMG)" > "$(DIST_DMG).sha256"
	@rm -rf "$(DIST_DIR)/stage"
	@mkdir -p "$(RELEASE_DIR)/BlacksmithApp"
	@cp -f "$(DIST_DMG)" "$(DIST_DMG).sha256" "$(RELEASE_DIR)/BlacksmithApp/"
	@echo "Built full distributable DMG: $(DIST_DMG) ($$(du -h "$(DIST_DMG)" | awk '{print $$1}')) -> $(RELEASE_DIR)/BlacksmithApp/"

clean:
	rm -rf $(BUILD)

-include $(wildcard $(OBJ)/*.d)
