- **Timestamp:** 2026-12-21
- **Core Idea:** Keep `ClipDump.dmg` clean with only `ClipDump` → `Applications`, and install the `clipdump` CLI command automatically on launch from `/Applications` (plus an on-demand `Install 'clipdump' in PATH` action in Settings and the menu bar, like VS Code), paired with `./install` and `./cleanup`.

### Implemented Files
- `scripts/build-dmg.sh`: Clean 2-icon DMG (`ClipDump.app` + `Applications`), cached Retina background, `DMG_ZLIB_LEVEL` support, `SKIP_CLI_LINK=1`.
- `scripts/clipdump.swift`: Added `CLIShellInstaller` (auto-installs `clipdump` when launched from `/Applications` or `~/Applications`, plus `Install 'clipdump' in PATH` / `Uninstall` in Settings and menus) and `--cli` support.
- `scripts/build-app.sh`: Cached `AppIcon.icns`, `SWIFT_OPT`, automatic `clipdump` Keychain Code Signing identity with safe `-` fallback.
- `install` & `cleanup`: Separated DMG build/open (`./install`) from post-install unmount + repo/DMG deletion (`./cleanup`).
- `README.md`: Updated Fast Install steps.
