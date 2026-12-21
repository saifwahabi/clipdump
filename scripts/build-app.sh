#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Clip Dump"
BUNDLE_NAME="ClipDump.app"
BUILD_DIR="$ROOT_DIR/build"
BIN_DIR="$ROOT_DIR/bin"
APP_DIR="$BUILD_DIR/$BUNDLE_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$BIN_DIR" "$MACOS_DIR" "$RES_DIR"

ARCH="$(uname -m)"
HOST_VER="$(sw_vers -productVersion | awk -F. '{print $1"."($2==""?"0":$2)}')"
MIN_VER="12.0"
SWIFT_OPT="${SWIFT_OPT:--O}"

echo "▸ Compiling CLI binary -> bin/clipdump ($ARCH, min macOS $MIN_VER, $SWIFT_OPT)"
if ! swiftc "$SWIFT_OPT" -target "${ARCH}-apple-macosx${MIN_VER}" "$ROOT_DIR/scripts/clipdump.swift" "$ROOT_DIR/scripts/life.swift" -o "$BIN_DIR/clipdump"; then
    echo "▸ Fallback: compiling for host macOS $HOST_VER"
    MIN_VER="$HOST_VER"
    swiftc "$SWIFT_OPT" "$ROOT_DIR/scripts/clipdump.swift" "$ROOT_DIR/scripts/life.swift" -o "$BIN_DIR/clipdump"
fi
chmod +x "$BIN_DIR/clipdump"
ln -sfn "clipdump" "$BIN_DIR/router"
rm -f "$ROOT_DIR/router" "$ROOT_DIR/clipdump"
ln -sfn "bin/clipdump" "$ROOT_DIR/clipdump"
ln -sfn "bin/clipdump" "$ROOT_DIR/router"

echo "▸ Copying executable into $BUNDLE_NAME"
cp "$BIN_DIR/clipdump" "$MACOS_DIR/ClipDump"
chmod +x "$MACOS_DIR/ClipDump"

TMP_ICON_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_ICON_DIR"' EXIT
ICONSET_DIR="$TMP_ICON_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

CUSTOM_ICON=""
for candidate in \
    "$ROOT_DIR/assets/AppIcon.png" \
    "$ROOT_DIR/assets/app-icon.png" \
    "$ROOT_DIR/assets/icon.png" \
    "$ROOT_DIR/AppIcon.png"; do
    if [[ -f "$candidate" ]]; then
        CUSTOM_ICON="$candidate"
        break
    fi
done

CACHED_ICNS="$BUILD_DIR/AppIcon.icns"
ICON_STAMP="$BUILD_DIR/.icon-stamp"
ICON_MTIME="default"
if [[ -n "$CUSTOM_ICON" ]]; then
    ICON_MTIME="$(stat -f '%m' "$CUSTOM_ICON" 2>/dev/null || echo 0)"
fi
SCRIPT_MTIME="$(stat -f '%m' "${BASH_SOURCE[0]}" 2>/dev/null || echo 0)"
WANT_STAMP="${CUSTOM_ICON:-default}|${ICON_MTIME}|${SCRIPT_MTIME}"

if [[ -f "$CACHED_ICNS" && -f "$ICON_STAMP" && "$(cat "$ICON_STAMP" 2>/dev/null || true)" == "$WANT_STAMP" ]]; then
    echo "▸ Using cached AppIcon.icns"
    cp "$CACHED_ICNS" "$RES_DIR/AppIcon.icns"
else
if [[ -n "$CUSTOM_ICON" ]]; then
    echo "▸ Processing custom icon: $CUSTOM_ICON"
    /usr/bin/swift - "$CUSTOM_ICON" "$TMP_ICON_DIR/base.png" <<'SWIFT'
import AppKit

let srcPath = CommandLine.arguments[1]
let outPath = CommandLine.arguments[2]
let outSize: CGFloat = 1024

guard let srcImg = NSImage(contentsOfFile: srcPath),
      let tiff = srcImg.tiffRepresentation,
      let srcRep = NSBitmapImageRep(data: tiff) else {
    exit(1)
}

let w = srcRep.pixelsWide
let h = srcRep.pixelsHigh

// Detect bright squircle bounds if image has a dark outer background
var minX = w, minY = h, maxX = 0, maxY = 0
for y in stride(from: 0, to: h, by: 2) {
    for x in stride(from: 0, to: w, by: 2) {
        if let col = srcRep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
            let bright = (col.redComponent + col.greenComponent + col.blueComponent) / 3.0
            let sat = max(col.redComponent, max(col.greenComponent, col.blueComponent)) - min(col.redComponent, min(col.greenComponent, col.blueComponent))
            if col.alphaComponent > 0.5 && (bright > 0.25 || sat > 0.15) {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }
}

// Keep centered squircle crop (ignoring tiny bottom indicator dot if present)
let spanX = maxX - minX
let cropRect: NSRect
if spanX > Int(Double(w) * 0.45) && spanX < Int(Double(w) * 0.96) {
    let side = CGFloat(spanX)
    let cx = CGFloat(minX + maxX) / 2.0
    let topY = CGFloat(minY)
    let flippedY = CGFloat(h) - topY - side
    cropRect = NSRect(x: cx - side / 2.0, y: max(0, flippedY), width: side, height: side)
} else {
    cropRect = NSRect(x: 0, y: 0, width: CGFloat(w), height: CGFloat(h))
}

let outRep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(outSize),
    pixelsHigh: Int(outSize),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!

NSGraphicsContext.saveGraphicsState()
if let ctx = NSGraphicsContext(bitmapImageRep: outRep) {
    NSGraphicsContext.current = ctx
    let canvas = NSRect(x: 0, y: 0, width: outSize, height: outSize)
    let insetRect = canvas.insetBy(dx: 76, dy: 76)
    let squircle = NSBezierPath(roundedRect: insetRect, xRadius: insetRect.width * 0.2237, yRadius: insetRect.height * 0.2237)
    squircle.addClip()
    srcImg.draw(in: insetRect, from: cropRect, operation: .sourceOver, fraction: 1.0)
}
NSGraphicsContext.restoreGraphicsState()

if let png = outRep.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: outPath))
}
SWIFT
else
    echo "▸ Generating default tray app icon (place custom image at assets/AppIcon.png to override)"
    /usr/bin/swift - "$TMP_ICON_DIR/base.png" <<'SWIFT'
import AppKit

let outPath = CommandLine.arguments[1]
let size: CGFloat = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(size),
    pixelsHigh: Int(size),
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
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let bgRect = rect.insetBy(dx: 84, dy: 84)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 196, yRadius: 196)
    let cg = ctx.cgContext

    cg.saveGState()
    bgPath.addClip()
    let bgTop = NSColor(srgbRed: 0.22, green: 0.72, blue: 0.96, alpha: 1.0).cgColor
    let bgBot = NSColor(srgbRed: 0.14, green: 0.45, blue: 0.88, alpha: 1.0).cgColor
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [bgTop, bgBot] as CFArray, locations: [0, 1]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: 512, y: 940), end: CGPoint(x: 512, y: 84), options: [])
    }
    cg.restoreGState()

    // Tray icon
    let s: CGFloat = 34.0
    let ox: CGFloat = 512 - 9 * s
    let oy: CGFloat = 512 - 8.5 * s
    let tray = CGMutablePath()
    tray.move(to: CGPoint(x: ox + 3.1 * s, y: oy + 10.2 * s))
    tray.addLine(to: CGPoint(x: ox + 5.5 * s, y: oy + 10.2 * s))
    tray.addLine(to: CGPoint(x: ox + 6.4 * s, y: oy + 7.4 * s))
    tray.addLine(to: CGPoint(x: ox + 11.6 * s, y: oy + 7.4 * s))
    tray.addLine(to: CGPoint(x: ox + 12.5 * s, y: oy + 10.2 * s))
    tray.addLine(to: CGPoint(x: ox + 14.9 * s, y: oy + 10.2 * s))
    tray.addLine(to: CGPoint(x: ox + 15.6 * s, y: oy + 4.1 * s))
    tray.addQuadCurve(to: CGPoint(x: ox + 13.7 * s, y: oy + 2.3 * s), control: CGPoint(x: ox + 15.6 * s, y: oy + 2.3 * s))
    tray.addLine(to: CGPoint(x: ox + 4.3 * s, y: oy + 2.3 * s))
    tray.addQuadCurve(to: CGPoint(x: ox + 2.4 * s, y: oy + 4.1 * s), control: CGPoint(x: ox + 2.4 * s, y: oy + 2.3 * s))
    tray.closeSubpath()

    cg.setFillColor(NSColor.white.withAlphaComponent(0.94).cgColor)
    cg.addPath(tray)
    cg.fillPath()

    let cx = ox + 9.0 * s
    let cy = oy + 12.8 * s
    let r = 3.6 * s
    let k = r * 0.22
    let sp = CGMutablePath()
    sp.move(to: CGPoint(x: cx, y: cy + r))
    sp.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + k, y: cy + k))
    sp.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx + k, y: cy - k))
    sp.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - k, y: cy - k))
    sp.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx - k, y: cy + k))
    sp.closeSubpath()
    cg.addPath(sp)
    cg.fillPath()
}
NSGraphicsContext.restoreGraphicsState()

if let png = rep.representation(using: .png, properties: [:]) {
    try png.write(to: URL(fileURLWithPath: outPath))
}
SWIFT
fi

if [[ -f "$TMP_ICON_DIR/base.png" ]]; then
    for px in 16 32 128 256 512; do
        sips -z "$px" "$px" "$TMP_ICON_DIR/base.png" --out "$ICONSET_DIR/icon_${px}x${px}.png" >/dev/null
        px2=$((px * 2))
        sips -z "$px2" "$px2" "$TMP_ICON_DIR/base.png" --out "$ICONSET_DIR/icon_${px}x${px}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
    cp "$RES_DIR/AppIcon.icns" "$CACHED_ICNS"
    printf '%s' "$WANT_STAMP" > "$ICON_STAMP"
fi
fi

echo "▸ Writing Info.plist (LSMinimumSystemVersion=$MIN_VER)"
cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>ClipDump</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.clip-dump</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>$MIN_VER</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSCalendarsUsageDescription</key>
    <string>Clip Dump reads and manages calendar events when you invoke @@calendar commands.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Clip Dump reads and manages calendar events when you invoke @@calendar commands.</string>
    <key>NSRemindersUsageDescription</key>
    <string>Clip Dump reads and manages reminders when you invoke @@reminders commands.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>Clip Dump reads and manages reminders when you invoke @@reminders commands.</string>
    <key>NSContactsUsageDescription</key>
    <string>Clip Dump looks up contact emails and phone numbers locally for @@contacts, @@mail, and @@messages commands.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Clip Dump communicates with Terminal, Mail, and Messages when you explicitly run those commands.</string>
</dict>
</plist>
PLIST

echo "▸ Signing & registering $BUNDLE_NAME"
xattr -cr "$APP_DIR" >/dev/null 2>&1 || true
DESIRED_IDENTITY="${CODESIGN_IDENTITY:-clipdump}"
if [[ "$DESIRED_IDENTITY" != "-" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$DESIRED_IDENTITY\""; then
        CODESIGN_IDENTITY="$DESIRED_IDENTITY"
        echo "   Code signing identity: $CODESIGN_IDENTITY"
    else
        echo "   Identity '$DESIRED_IDENTITY' not found in Keychain; using ad-hoc ('-')."
        echo "   Tip: Create a 'Code Signing' certificate named '$DESIRED_IDENTITY' in Keychain Access to preserve permissions across rebuilds."
        CODESIGN_IDENTITY="-"
    fi
else
    CODESIGN_IDENTITY="-"
fi

if ! codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_DIR" >/dev/null 2>&1; then
    echo "   Fallback: signing ad-hoc ('-')"
    codesign --force --deep --sign - "$APP_DIR"
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" >/dev/null 2>&1 || true

if [[ "${SKIP_CLI_LINK:-0}" != "1" ]]; then
    if [[ -d "/opt/homebrew/bin" && -w "/opt/homebrew/bin" ]]; then
        ln -sfn "$BIN_DIR/clipdump" "/opt/homebrew/bin/clipdump"
        echo "   Linked CLI: /opt/homebrew/bin/clipdump"
    elif [[ -d "/usr/local/bin" && -w "/usr/local/bin" ]]; then
        ln -sfn "$BIN_DIR/clipdump" "/usr/local/bin/clipdump"
        echo "   Linked CLI: /usr/local/bin/clipdump"
    else
        mkdir -p "$HOME/.local/bin"
        ln -sfn "$BIN_DIR/clipdump" "$HOME/.local/bin/clipdump"
        echo "   Linked CLI: $HOME/.local/bin/clipdump"
    fi
fi

echo "✅ Built $APP_DIR"
echo "   Run CLI:   clipdump (or ./clipdump)"
echo "   Open App:  open \"$APP_DIR\""
