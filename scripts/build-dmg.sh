#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Clip Dump"
BUNDLE_NAME="ClipDump.app"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/$BUNDLE_NAME"
DMG_FINAL="$BUILD_DIR/ClipDump.dmg"
VOL_NAME="Install Clip Dump"

if [[ "${SKIP_BUILD:-0}" != "1" || ! -d "$APP_DIR" ]]; then
    SKIP_CLI_LINK=1 "$ROOT_DIR/scripts/build-app.sh"
fi

TMP_DMG_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DMG_DIR"' EXIT

STAGE_DIR="$TMP_DMG_DIR/stage"
BG_DIR="$STAGE_DIR/.background"
DMG_RW="$TMP_DMG_DIR/temp.dmg"

mkdir -p "$BG_DIR"
cp -R "$APP_DIR" "$STAGE_DIR/$BUNDLE_NAME"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/Install CLI.command" <<'CLI_CMD'
#!/usr/bin/env bash
set -euo pipefail

APP_PATH=""
if [[ -d "/Applications/ClipDump.app" ]]; then
    APP_PATH="/Applications/ClipDump.app"
elif [[ -d "$HOME/Applications/ClipDump.app" ]]; then
    APP_PATH="$HOME/Applications/ClipDump.app"
else
    echo "✖ ClipDump.app not found in /Applications or ~/Applications."
    echo "  Drag ClipDump.app into Applications first, then run Install CLI.command again."
    read -r -p "Press Enter to close..." _
    exit 1
fi

xattr -dr com.apple.quarantine "$APP_PATH" >/dev/null 2>&1 || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_PATH" >/dev/null 2>&1 || true

CLI_DIR=""
if [[ -d "/opt/homebrew/bin" && -w "/opt/homebrew/bin" ]]; then
    CLI_DIR="/opt/homebrew/bin"
elif [[ -d "/usr/local/bin" && -w "/usr/local/bin" ]]; then
    CLI_DIR="/usr/local/bin"
else
    CLI_DIR="$HOME/.local/bin"
    mkdir -p "$CLI_DIR"
fi

CLI_TARGET="$CLI_DIR/clipdump"
rm -f "$CLI_TARGET"
cat > "$CLI_TARGET" <<EOF
#!/usr/bin/env bash
exec "$APP_PATH/Contents/MacOS/ClipDump" --cli "\$@"
EOF
chmod +x "$CLI_TARGET"

if [[ "$CLI_DIR" == "$HOME/.local/bin" ]] && [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
    ZSHRC="$HOME/.zshrc"
    if [[ ! -f "$ZSHRC" ]] || ! grep -q '\.local/bin' "$ZSHRC"; then
        printf '\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$ZSHRC"
        echo "▸ Added ~/.local/bin to ~/.zshrc (restart Terminal or run: source ~/.zshrc)"
    fi
fi

echo "✅ Installed Terminal command: $CLI_TARGET"
echo "   Run: clipdump"
read -r -p "Press Enter to close..." _
CLI_CMD
chmod +x "$STAGE_DIR/Install CLI.command"

CACHED_BG="$BUILD_DIR/installer-bg.tiff"
BG_STAMP="$BUILD_DIR/.bg-stamp"
DMG_SCRIPT_MTIME="$(stat -f '%m' "${BASH_SOURCE[0]}" 2>/dev/null || echo 0)"
if [[ -f "$CACHED_BG" && -f "$BG_STAMP" && "$(cat "$BG_STAMP" 2>/dev/null || true)" == "$DMG_SCRIPT_MTIME" ]]; then
    echo "▸ Using cached Retina installer background"
    cp "$CACHED_BG" "$BG_DIR/installer-bg.tiff"
else
echo "▸ Designing Retina HiDPI installer background (660x400 @1x + @2x)"
/usr/bin/swift - "$TMP_DMG_DIR/installer-bg@1x.png" "$TMP_DMG_DIR/installer-bg@2x.png" <<'SWIFT'
import AppKit

let out1x = CommandLine.arguments[1]
let out2x = CommandLine.arguments[2]
let w: CGFloat = 660
let h: CGFloat = 400

func renderBackground(scale: Int, outPath: String) throws {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(w) * scale,
        pixelsHigh: Int(h) * scale,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
        NSGraphicsContext.current = ctx
        let cg = ctx.cgContext
        cg.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        cg.setShouldSmoothFonts(true)

        // Clean Apple Light Frosted Gradient Backdrop
        let cTop = NSColor(srgbRed: 0.97, green: 0.98, blue: 0.995, alpha: 1.0).cgColor
        let cBot = NSColor(srgbRed: 0.91, green: 0.94, blue: 0.975, alpha: 1.0).cgColor
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [cTop, cBot] as CFArray, locations: [0, 1]) {
            cg.drawLinearGradient(grad, start: CGPoint(x: w / 2, y: h), end: CGPoint(x: w / 2, y: 0), options: [])
        }

        // Subtle soft sky-blue glow behind app slot
        let glowCenter = CGPoint(x: 175, y: 185)
        let glowCols = [
            NSColor(srgbRed: 0.18, green: 0.55, blue: 1.0, alpha: 0.12).cgColor,
            NSColor(srgbRed: 0.18, green: 0.55, blue: 1.0, alpha: 0.0).cgColor
        ] as CFArray
        if let rad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowCols, locations: [0, 1]) {
            cg.drawRadialGradient(rad, startCenter: glowCenter, startRadius: 6, endCenter: glowCenter, endRadius: 175, options: [])
        }

        // Title & Subtitle
        let titleAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 22, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1.0)
        ]
        let subAttr: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor(srgbRed: 0.25, green: 0.29, blue: 0.36, alpha: 0.78)
        ]

        let titleStr = NSAttributedString(string: "Clip Dump", attributes: titleAttr)
        let titleSize = titleStr.size()
        titleStr.draw(at: NSPoint(x: (w - titleSize.width) / 2, y: h - 66))

        let subStr = NSAttributedString(string: "Drag Clip Dump into Applications to install", attributes: subAttr)
        let subSize = subStr.size()
        subStr.draw(at: NSPoint(x: (w - subSize.width) / 2, y: h - 92))

        // Crisp light glass drop pads under App (x=175) and Applications (x=485)
        func drawPad(cx: CGFloat, cy: CGFloat) {
            let padRect = NSRect(x: cx - 78, y: cy - 82, width: 156, height: 164)
            let padPath = NSBezierPath(roundedRect: padRect, xRadius: 20, yRadius: 20)
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: -4), blur: 16, color: NSColor.black.withAlphaComponent(0.06).cgColor)
            NSColor.white.withAlphaComponent(0.84).setFill()
            padPath.fill()
            cg.restoreGState()
            NSColor.black.withAlphaComponent(0.08).setStroke()
            padPath.lineWidth = 1.0
            padPath.stroke()
        }
        drawPad(cx: 175, cy: 196)
        drawPad(cx: 485, cy: 196)

        // Bottom CLI pill slot
        let cliRect = NSRect(x: 205, y: 26, width: 250, height: 76)
        let cliPath = NSBezierPath(roundedRect: cliRect, xRadius: 16, yRadius: 16)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -3), blur: 12, color: NSColor.black.withAlphaComponent(0.05).cgColor)
        NSColor.white.withAlphaComponent(0.76).setFill()
        cliPath.fill()
        cg.restoreGState()
        NSColor.black.withAlphaComponent(0.08).setStroke()
        cliPath.lineWidth = 1.0
        cliPath.stroke()

        // Sleek Guided Directional Arrow (App -> Applications)
        let arrowY: CGFloat = 206
        let startX: CGFloat = 278
        let endX: CGFloat = 382

        let arrowPath = NSBezierPath()
        arrowPath.lineWidth = 3.5
        arrowPath.lineCapStyle = .round
        arrowPath.lineJoinStyle = .round
        arrowPath.move(to: NSPoint(x: startX, y: arrowY))
        arrowPath.line(to: NSPoint(x: endX, y: arrowY))

        arrowPath.move(to: NSPoint(x: endX - 15, y: arrowY + 12))
        arrowPath.line(to: NSPoint(x: endX, y: arrowY))
        arrowPath.line(to: NSPoint(x: endX - 15, y: arrowY - 12))

        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 8, color: NSColor(srgbRed: 0.14, green: 0.48, blue: 0.98, alpha: 0.28).cgColor)
        NSColor(srgbRed: 0.14, green: 0.48, blue: 0.98, alpha: 0.95).setStroke()
        arrowPath.stroke()
        cg.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: outPath))
    }
}

try renderBackground(scale: 1, outPath: out1x)
try renderBackground(scale: 2, outPath: out2x)
SWIFT

tiffutil -cathidpicheck "$TMP_DMG_DIR/installer-bg@1x.png" "$TMP_DMG_DIR/installer-bg@2x.png" -out "$BG_DIR/installer-bg.tiff"
cp "$BG_DIR/installer-bg.tiff" "$CACHED_BG"
printf '%s' "$DMG_SCRIPT_MTIME" > "$BG_STAMP"
fi

echo "▸ Creating DMG image"
rm -f "$DMG_FINAL"
hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE_DIR" -ov -format UDRW -fs HFS+ "$DMG_RW" >/dev/null

MOUNT_POINT="/Volumes/$VOL_NAME"
if [[ -d "$MOUNT_POINT" ]]; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
fi

hdiutil attach -readwrite -noverify -noautoopen "$DMG_RW" >/dev/null
sleep 1

ICON_SRC="$APP_DIR/Contents/Resources/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
    echo "▸ Applying custom volume icon"
    cp "$ICON_SRC" "$MOUNT_POINT/.VolumeIcon.icns"
    chflags hidden "$MOUNT_POINT/.VolumeIcon.icns" 2>/dev/null || true

    FINDER_HEX="$(xattr -px com.apple.FinderInfo "$MOUNT_POINT" 2>/dev/null | tr -d ' \n' || true)"
    if [[ ${#FINDER_HEX} -eq 64 ]]; then
        BYTE8="${FINDER_HEX:16:2}"
        NEW_BYTE8="$(printf '%02x' $(( 16#$BYTE8 | 0x04 )))"
        FINDER_HEX="${FINDER_HEX:0:16}${NEW_BYTE8}${FINDER_HEX:18}"
    else
        FINDER_HEX="0000000000000000040000000000000000000000000000000000000000000000"
    fi
    xattr -wx com.apple.FinderInfo "$FINDER_HEX" "$MOUNT_POINT"

    if command -v SetFile >/dev/null 2>&1; then
        SetFile -a C "$MOUNT_POINT" >/dev/null 2>&1 || true
    fi
fi

echo "▸ Configuring Finder installer layout"
/usr/bin/osascript <<APPLESCRIPT || true
tell application "Finder"
    tell disk "$VOL_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {240, 180, 900, 620}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:installer-bg.tiff"
        set position of item "$BUNDLE_NAME" of container window to {175, 194}
        set position of item "Applications" of container window to {485, 194}
        set position of item "Install CLI.command" of container window to {330, 326}
        close
        open
        update without registering applications
        delay 1
    end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$MOUNT_POINT" >/dev/null 2>&1 || hdiutil detach "$MOUNT_POINT" -force >/dev/null

DMG_ZLIB_LEVEL="${DMG_ZLIB_LEVEL:-9}"
echo "▸ Compressing final installer (zlib-level=$DMG_ZLIB_LEVEL) -> $DMG_FINAL"
hdiutil convert "$DMG_RW" -format UDZO -imagekey "zlib-level=$DMG_ZLIB_LEVEL" -o "$DMG_FINAL" >/dev/null

ICON_SRC="$APP_DIR/Contents/Resources/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
    echo "▸ Applying custom icon to ClipDump.dmg & installer script"
    /usr/bin/swift - "$ICON_SRC" "$DMG_FINAL" "$ROOT_DIR/scripts/build-dmg.sh" <<'SWIFT' >/dev/null 2>&1 || true
import AppKit
if let img = NSImage(contentsOfFile: CommandLine.arguments[1]) {
    for target in CommandLine.arguments.dropFirst(2) {
        NSWorkspace.shared.setIcon(img, forFile: target, options: [])
    }
}
SWIFT
fi

echo "✅ Built installer DMG: $DMG_FINAL"
echo "   Open installer: open \"$DMG_FINAL\""
