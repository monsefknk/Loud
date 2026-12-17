// Renders text with ANSI colours (as `loud` prints it) into a PNG of a terminal window, for the README.
// macOS only:  swift scripts/terminal-png.swift input.txt output.png "window title"
import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 3, let text = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    print("usage: swift terminal-png.swift input.txt output.png [title]")
    exit(2)
}
let title = args.count > 3 ? args[3] : ""

struct RGB: Equatable {
    var r: CGFloat, g: CGFloat, b: CGFloat
    init(_ r: Int, _ g: Int, _ b: Int) { (self.r, self.g, self.b) = (CGFloat(r) / 255, CGFloat(g) / 255, CGFloat(b) / 255) }
    func cg(_ alpha: CGFloat = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: alpha) }
}

struct Style: Equatable {
    var fg: RGB?
    var bg: RGB?
    var bold = false
    var dim = false
}

func palette(_ n: Int) -> RGB {
    let base = [(0, 0, 0), (205, 49, 49), (13, 188, 121), (229, 229, 16), (36, 114, 200), (188, 63, 188), (17, 168, 205), (229, 229, 229),
                (102, 102, 102), (241, 76, 76), (35, 209, 139), (245, 245, 67), (59, 142, 234), (214, 112, 214), (41, 184, 219), (255, 255, 255)]
    if n < 16 { return RGB(base[n].0, base[n].1, base[n].2) }
    if n < 232 {
        let levels = [0, 95, 135, 175, 215, 255], i = n - 16
        return RGB(levels[i / 36], levels[i / 6 % 6], levels[i % 6])
    }
    let v = 8 + (n - 232) * 10
    return RGB(v, v, v)
}

// Parse into rows of (character, style).
var rows: [[(Character, Style)]] = [[]]
var style = Style()
let chars = Array(text)
var i = 0
while i < chars.count {
    if chars[i] == "\u{1B}", i + 1 < chars.count, chars[i + 1] == "[" {
        var j = i + 2, params = ""
        while j < chars.count, !chars[j].isLetter { params.append(chars[j]); j += 1 }
        if j < chars.count, chars[j] == "m" {
            let codes = params.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            var k = 0
            while k < codes.count {
                switch codes[k] {
                case 0: style = Style()
                case 1: style.bold = true
                case 2: style.dim = true
                case 22: style.bold = false; style.dim = false
                case 30...37: style.fg = palette(codes[k] - 30)
                case 90...97: style.fg = palette(codes[k] - 82)
                case 39: style.fg = nil
                case 40...47: style.bg = palette(codes[k] - 40)
                case 100...107: style.bg = palette(codes[k] - 92)
                case 49: style.bg = nil
                case 38, 48:
                    var color: RGB?
                    if k + 2 < codes.count, codes[k + 1] == 5 { color = palette(codes[k + 2]); k += 2 }
                    else if k + 4 < codes.count, codes[k + 1] == 2 { color = RGB(codes[k + 2], codes[k + 3], codes[k + 4]); k += 4 }
                    if codes[k - (color == nil ? 0 : (codes[k - 1] == 5 || k < 4 ? 2 : 4))] == 38 { style.fg = color } else { style.bg = color }
                default: break
                }
                k += 1
            }
        }
        i = j + 1
        continue
    }
    if chars[i] == "\n" { rows.append([]) } else { rows[rows.count - 1].append((chars[i], style)) }
    i += 1
}
while rows.last?.isEmpty == true { rows.removeLast() }

// Layout.
let fontSize: CGFloat = 14, scale: CGFloat = 2
let regular = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
let bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
let chessFont = NSFont(name: "AppleSymbols", size: fontSize * 1.55) ?? regular
let cell = ("M" as NSString).size(withAttributes: [.font: regular]).width
let line = (fontSize * 1.42).rounded()
let pad: CGFloat = 18, bar: CGFloat = 30, margin: CGFloat = 28
let columns = CGFloat(rows.map(\.count).max() ?? 0)
let window = CGSize(width: (pad * 2 + columns * cell).rounded(), height: (bar + pad * 2 + CGFloat(rows.count) * line).rounded())
let size = CGSize(width: window.width + margin * 2, height: window.height + margin * 2)

let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.scaleBy(x: scale, y: scale)
let frame = CGRect(x: margin, y: margin, width: window.width, height: window.height)
let shape = CGPath(roundedRect: frame, cornerWidth: 11, cornerHeight: 11, transform: nil)
let background = RGB(28, 28, 30), foreground = RGB(229, 229, 231)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(shape)
ctx.setFillColor(background.cg())
ctx.fillPath()
ctx.restoreGState()
ctx.addPath(shape)
ctx.clip()
ctx.setFillColor(RGB(44, 44, 46).cg())
ctx.fill(CGRect(x: frame.minX, y: frame.maxY - bar, width: frame.width, height: bar))
ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
ctx.fill(CGRect(x: frame.minX, y: frame.maxY - bar - 0.5, width: frame.width, height: 0.5))
for (n, c) in [RGB(255, 95, 87), RGB(254, 188, 46), RGB(40, 200, 64)].enumerated() {
    ctx.setFillColor(c.cg())
    ctx.fillEllipse(in: CGRect(x: frame.minX + 13 + CGFloat(n) * 20, y: frame.maxY - bar / 2 - 6, width: 12, height: 12))
}

func draw(_ s: String, font: NSFont, color: CGColor, x: CGFloat, baseline: CGFloat, center: CGFloat? = nil) {
    let attributed = NSAttributedString(string: s, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
    let ctLine = CTLineCreateWithAttributedString(attributed)
    let width = CTLineGetTypographicBounds(ctLine, nil, nil, nil)
    ctx.textPosition = CGPoint(x: center.map { x + ($0 - CGFloat(width)) / 2 } ?? x, y: baseline)
    CTLineDraw(ctLine, ctx)
}

if !title.isEmpty {
    let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    draw(title, font: titleFont, color: RGB(160, 160, 165).cg(), x: frame.minX, baseline: frame.maxY - bar / 2 - 4.5, center: frame.width)
}

let top = frame.maxY - bar - pad
for (r, row) in rows.enumerated() {
    let y = top - CGFloat(r + 1) * line
    for (c, item) in row.enumerated() {
        let x = frame.minX + pad + CGFloat(c) * cell
        if let bg = item.1.bg {
            ctx.setFillColor(bg.cg())
            ctx.fill(CGRect(x: x.rounded(.down), y: y, width: (cell + 1).rounded(.up), height: line))
        }
        guard item.0 != " " else { continue }
        let color = (item.1.fg ?? foreground).cg(item.1.dim ? 0.5 : 1)
        if let scalar = item.0.unicodeScalars.first, (0x2654...0x265F).contains(scalar.value) {
            // Chess pieces: drawn a little larger than the text and centred in their square, as a terminal font with its own pieces would.
            let attributed = NSAttributedString(string: String(item.0), attributes: [.font: chessFont, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            let bounds = CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)
            ctx.textPosition = CGPoint(x: x + (cell - bounds.width) / 2 - bounds.minX, y: y + (line - bounds.height) / 2 - bounds.minY)
            CTLineDraw(ctLine, ctx)
            continue
        }
        draw(String(item.0), font: item.1.bold ? bold : regular, color: color, x: x, baseline: y + (line - fontSize) / 2 + 3, center: cell)
    }
}

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(args[2]) (\(Int(size.width * scale))×\(Int(size.height * scale)))")
