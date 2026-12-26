#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> 1. 编译 Release 二进制"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/PureRemoteMic"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "错误：未找到编译产物 $BIN_PATH"
    exit 1
fi

APP_DIR="$ROOT_DIR/build/PureRemoteMic.app"
ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
ICON_PNG="$ROOT_DIR/build/icon_1024.png"

echo "==> 2. 清理并创建 .app 目录结构"
rm -rf "$APP_DIR" "$ICONSET_DIR" "$ICON_PNG"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$ICONSET_DIR"

echo "==> 3. 生成原创矢量风格图标"
swift - "$ICON_PNG" <<'SWIFT'
import AppKit

let outPath = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

// 圆角背景渐变
let rect = NSRect(origin: .zero, size: size).insetBy(dx: 80, dy: 80)
let bgPath = NSBezierPath(roundedRect: rect, xRadius: 196, yRadius: 196)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.11, green: 0.24, blue: 0.48, alpha: 1.0),
    NSColor(calibratedRed: 0.06, green: 0.12, blue: 0.24, alpha: 1.0),
])!
gradient.draw(in: bgPath, angle: -90)

// 微妙高光描边
NSColor.white.withAlphaComponent(0.18).setStroke()
bgPath.lineWidth = 6
bgPath.stroke()

// 简洁遥控器轮廓
let remoteRect = NSRect(x: 340, y: 205, width: 210, height: 614)
let remotePath = NSBezierPath(roundedRect: remoteRect, xRadius: 56, yRadius: 56)
let remoteGrad = NSGradient(colors: [
    NSColor(calibratedWhite: 0.94, alpha: 1.0),
    NSColor(calibratedWhite: 0.78, alpha: 1.0),
])!
remoteGrad.draw(in: remotePath, angle: 0)

// 方向圆环
let ringRect = NSRect(x: 380, y: 515, width: 130, height: 130)
NSColor(calibratedWhite: 0.16, alpha: 1.0).setFill()
NSBezierPath(ovalIn: ringRect).fill()
let okRect = ringRect.insetBy(dx: 36, dy: 36)
NSColor(calibratedWhite: 0.30, alpha: 1.0).setFill()
NSBezierPath(ovalIn: okRect).fill()

// 麦克风指示点
NSColor(calibratedRed: 0.22, green: 0.62, blue: 1.0, alpha: 1.0).setFill()
NSBezierPath(ovalIn: NSRect(x: 472, y: 702, width: 42, height: 42)).fill()

// 下方按键装饰
NSColor(calibratedWhite: 0.18, alpha: 1.0).setFill()
NSBezierPath(ovalIn: NSRect(x: 386, y: 416, width: 46, height: 46)).fill()
NSBezierPath(roundedRect: NSRect(x: 458, y: 346, width: 46, height: 116), xRadius: 23, yRadius: 23).fill()
NSBezierPath(ovalIn: NSRect(x: 386, y: 346, width: 46, height: 46)).fill()
NSBezierPath(ovalIn: NSRect(x: 386, y: 278, width: 46, height: 46)).fill()
NSBezierPath(ovalIn: NSRect(x: 458, y: 278, width: 46, height: 46)).fill()

// 右侧声波弧线
let waveCenter = NSPoint(x: 560, y: 512)
NSColor(calibratedRed: 0.32, green: 0.74, blue: 1.0, alpha: 0.95).setStroke()
for (idx, radius) in [75.0, 130.0, 185.0].enumerated() {
    let arc = NSBezierPath()
    arc.lineWidth = CGFloat(24 - idx * 3)
    arc.lineCapStyle = .round
    arc.appendArc(withCenter: waveCenter, radius: CGFloat(radius), startAngle: -42, endAngle: 42)
    arc.stroke()
}

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("图标生成失败\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outPath))
SWIFT

for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$ICON_PNG" --out "$ICONSET_DIR/icon_${s}x${s}.png" >/dev/null
    s2=$((s * 2))
    sips -z "$s2" "$s2" "$ICON_PNG" --out "$ICONSET_DIR/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR" "$ICON_PNG"

echo "==> 4. 组装并签名应用包"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/PureRemoteMic"
chmod 755 "$APP_DIR/Contents/MacOS/PureRemoteMic"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"

codesign --force --deep --timestamp=none --sign - \
    --identifier com.pureremotemic.app \
    --requirements '=designated => identifier "com.pureremotemic.app"' \
    "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> 打包完成：$APP_DIR"
du -sh "$APP_DIR"
