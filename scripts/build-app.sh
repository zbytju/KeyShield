#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="KeyShield"
VERSION="1.0.0"
BUILD_NUM="10000"
BUILD_CONFIG="release"
INSTALL_APP=false
LAUNCH_APP=false
RUN_TESTS=false
PACKAGE_DIST=false
UNIVERSAL=true

for arg in "$@"; do
    case "$arg" in
        debug|release) BUILD_CONFIG="$arg" ;;
        --install) INSTALL_APP=true ;;
        --launch) LAUNCH_APP=true ;;
        --test) RUN_TESTS=true ;;
        --package) PACKAGE_DIST=true ;;
        --universal) UNIVERSAL=true ;;
        --native) UNIVERSAL=false ;;
        *)
            echo "Unknown argument: $arg" >&2
            exit 1
            ;;
    esac
done

cd "$ROOT_DIR"

if $RUN_TESTS; then
    echo "==> Running KeyShieldCoreSelfTest..."
    swift run KeyShieldCoreSelfTest
fi

APP_DIR="$ROOT_DIR/dist/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
rm -rf "$APP_DIR"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

if $UNIVERSAL; then
    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, Universal arm64 + x86_64)..."
    swift build -c "$BUILD_CONFIG" --arch arm64 --arch x86_64 --product "$APP_NAME"
    BIN_PATH="$(swift build -c "$BUILD_CONFIG" --arch arm64 --arch x86_64 --show-bin-path)/${APP_NAME}"
    ARCH_TAG="universal"
else
    echo "==> Building ${APP_NAME} v${VERSION} (${BUILD_CONFIG}, native $(uname -m))..."
    swift build -c "$BUILD_CONFIG" --product "$APP_NAME"
    BIN_PATH="$(swift build -c "$BUILD_CONFIG" --show-bin-path)/${APP_NAME}"
    ARCH_TAG="$(uname -m)"
fi

cp "$BIN_PATH" "$CONTENTS/MacOS/${APP_NAME}"
chmod +x "$CONTENTS/MacOS/${APP_NAME}"

# Generate native macOS AppIcon.icns using Swift + AppKit
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT_EOF'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(String, CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(px),
        pixelsHigh: Int(px),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { continue }
    rep.size = NSSize(width: px, height: px)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: px, height: px)
    let inset = px * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = px * 0.22
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)

    // Minimal dark slate gradient matching native macOS utility aesthetic
    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.22, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.11, alpha: 1.0)
    )
    gradient?.draw(in: cardPath, angle: -90)

    NSColor.white.withAlphaComponent(0.14).setStroke()
    cardPath.lineWidth = max(1.0, px * 0.014)
    cardPath.stroke()

    let symbolSize = px * 0.44
    if let sym = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .medium)
            .applying(.init(paletteColors: [NSColor(calibratedWhite: 0.96, alpha: 1.0)]))
        if let styled = sym.withSymbolConfiguration(cfg) {
            let s = styled.size
            let target = px * 0.50
            let scale = target / max(s.width, s.height)
            let w = s.width * scale
            let h = s.height * scale
            let drawRect = NSRect(x: (px - w) / 2.0, y: (px - h) / 2.0, width: w, height: h)
            styled.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
    }

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
SWIFT_EOF

iconutil -c icns "$ICONSET_DIR" -o "$CONTENTS/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.keyshield.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> Ad-hoc code signing ${APP_DIR}..."
codesign --force --deep --sign - "$APP_DIR"
lipo -info "$CONTENTS/MacOS/${APP_NAME}"
echo "==> Built: ${APP_DIR}"

if $PACKAGE_DIST; then
    echo "==> Packaging release artifacts..."
    ZIP_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_TAG}.zip"
    DMG_NAME="${APP_NAME}-v${VERSION}-macOS-${ARCH_TAG}.dmg"
    STAGE_DIR="$ROOT_DIR/.build/dmg-stage"

    rm -rf "$STAGE_DIR" "$ROOT_DIR/dist/$ZIP_NAME" "$ROOT_DIR/dist/$DMG_NAME" "$ROOT_DIR/dist/SHA256SUMS.txt"
    mkdir -p "$STAGE_DIR"
    ditto "$APP_DIR" "$STAGE_DIR/${APP_NAME}.app"
    ln -s /Applications "$STAGE_DIR/Applications"

    ditto -c -k --norsrc --keepParent "$APP_DIR" "$ROOT_DIR/dist/$ZIP_NAME"
    hdiutil create \
        -volname "${APP_NAME} v${VERSION}" \
        -srcfolder "$STAGE_DIR" \
        -ov -format UDZO \
        "$ROOT_DIR/dist/$DMG_NAME" >/dev/null
    rm -rf "$STAGE_DIR"

    (cd "$ROOT_DIR/dist" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
    echo "==> Packaged:"
    ls -lh "$ROOT_DIR/dist/$DMG_NAME" "$ROOT_DIR/dist/$ZIP_NAME" "$ROOT_DIR/dist/SHA256SUMS.txt"
    cat "$ROOT_DIR/dist/SHA256SUMS.txt"
fi

if $INSTALL_APP; then
    echo "==> Installing to /Applications/${APP_NAME}.app..."
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/${APP_NAME}.app"
    ditto "$APP_DIR" "/Applications/${APP_NAME}.app"
    codesign --force --deep --sign - "/Applications/${APP_NAME}.app"
    echo "==> Installed: /Applications/${APP_NAME}.app"
fi

if $LAUNCH_APP; then
    if $INSTALL_APP; then
        open "/Applications/${APP_NAME}.app"
    else
        open "$APP_DIR"
    fi
    echo "==> Launched ${APP_NAME}."
fi
