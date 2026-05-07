#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p Resources

WORK="$(mktemp -d)"
trap "rm -rf '$WORK'" EXIT

# Tiny Swift program that draws a 1024x1024 master PNG using CoreGraphics:
# dark squircle + 75% progress ring in white. Same visual language as the
# in-app overlay so the dock icon recognizably belongs to this app.
cat > "$WORK/render.swift" << 'EOF'
import Cocoa

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

let bgPath = CGPath(
    roundedRect: CGRect(x: 0, y: 0, width: size, height: size),
    cornerWidth: size * 0.22,
    cornerHeight: size * 0.22,
    transform: nil
)
ctx.addPath(bgPath)
ctx.setFillColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0)
ctx.fillPath()

let center = CGPoint(x: size / 2, y: size / 2)
let radius = size * 0.30
let lineWidth = size * 0.07
ctx.setLineCap(.round)
ctx.setLineWidth(lineWidth)

// Faint full track.
ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.15)
ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
ctx.strokePath()

// Active 75% arc, starting from 12 o'clock.
ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1.0)
ctx.addArc(
    center: center,
    radius: radius,
    startAngle: -.pi / 2,
    endAngle: -.pi / 2 + .pi * 2 * 0.75,
    clockwise: false
)
ctx.strokePath()

img.unlockFocus()

guard let tiff = img.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("png encode failed\n", stderr); exit(1)
}
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
EOF

swiftc "$WORK/render.swift" -framework Cocoa -o "$WORK/render"
"$WORK/render" "$WORK/icon-1024.png"

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
# Apple's required iconset layout: each logical size at 1x and 2x.
for spec in \
    "16:icon_16x16.png" \
    "32:icon_16x16@2x.png" \
    "32:icon_32x32.png" \
    "64:icon_32x32@2x.png" \
    "128:icon_128x128.png" \
    "256:icon_128x128@2x.png" \
    "256:icon_256x256.png" \
    "512:icon_256x256@2x.png" \
    "512:icon_512x512.png" \
    "1024:icon_512x512@2x.png"; do
    SZ="${spec%%:*}"
    NAME="${spec##*:}"
    sips -z "$SZ" "$SZ" "$WORK/icon-1024.png" --out "$ICONSET/$NAME" >/dev/null
done

iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
echo "Created Resources/AppIcon.icns"
