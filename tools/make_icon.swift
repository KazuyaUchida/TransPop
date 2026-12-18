// アプリアイコン生成: swift tools/make_icon.swift <出力.png>  (1024x1024)
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// 背景（macOS アイコングリッド: 824px 角、角丸 185）
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bg = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
ctx.saveGState()
let sh = NSShadow(); sh.shadowColor = color(0x000000, 0.28); sh.shadowBlurRadius = 24; sh.shadowOffset = NSSize(width: 0, height: -10)
sh.set(); color(0x2F6BEA).setFill(); bg.fill()
ctx.restoreGState()
NSGradient(starting: color(0x5B9BFF), ending: color(0x2457D6))!.draw(in: bg, angle: -90)

// 吹き出し
func bubble(_ r: NSRect, tailLeft: Bool, fill: NSColor) {
    let p = NSBezierPath(roundedRect: r, xRadius: 70, yRadius: 70)
    let t = NSBezierPath()
    if tailLeft {
        t.move(to: NSPoint(x: r.minX + 70, y: r.minY + 10))
        t.line(to: NSPoint(x: r.minX + 30, y: r.minY - 70))
        t.line(to: NSPoint(x: r.minX + 160, y: r.minY + 10))
    } else {
        t.move(to: NSPoint(x: r.maxX - 70, y: r.minY + 10))
        t.line(to: NSPoint(x: r.maxX - 30, y: r.minY - 70))
        t.line(to: NSPoint(x: r.maxX - 160, y: r.minY + 10))
    }
    t.close()
    ctx.saveGState()
    let s = NSShadow(); s.shadowColor = color(0x000000, 0.22); s.shadowBlurRadius = 18; s.shadowOffset = NSSize(width: 0, height: -8)
    s.set(); fill.setFill(); p.fill(); t.fill()
    ctx.restoreGState()
}

func glyph(_ text: String, in r: NSRect, font: NSFont, color c: NSColor) {
    let ps = NSMutableParagraphStyle(); ps.alignment = .center
    let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: c, .paragraphStyle: ps]
    let size = (text as NSString).size(withAttributes: attr)
    (text as NSString).draw(in: NSRect(x: r.minX, y: r.midY - size.height / 2, width: r.width, height: size.height),
                            withAttributes: attr)
}

// 左上: 白い吹き出し「あ」
let r1 = NSRect(x: 170, y: 470, width: 420, height: 360)
bubble(r1, tailLeft: true, fill: .white)
glyph("あ", in: NSRect(x: 170, y: 540, width: 330, height: 290), font: NSFont(name: "HiraginoSans-W7", size: 220) ?? .boldSystemFont(ofSize: 220), color: color(0x2457D6))

// 右下: 黄色い吹き出し「A」
let r2 = NSRect(x: 430, y: 250, width: 420, height: 360)
bubble(r2, tailLeft: false, fill: color(0xFFC83D))
glyph("A", in: r2, font: .systemFont(ofSize: 270, weight: .heavy), color: color(0x1B2A4A))

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
