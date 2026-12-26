import Foundation
import CoreGraphics
import CoreText
import ImageIO
import Compression

/// Un trait ou un remplissage, en coordonnées du dessin (axe Y vers le haut).
struct Shape {
    var path: CGPath
    var color: UInt32 = 0x1d1d1f
    var filled = false
    /// Épaisseur en unités du dessin (fil de broderie) ; sinon un trait fin à l'écran.
    var width: CGFloat? = nil
}

/// Une image placée dans un dessin.
struct Picture {
    var image: CGImage
    var rect: CGRect
    var transform: CGAffineTransform
}

struct Label {
    var text: String
    var at: CGPoint
    var height: CGFloat
    var angle: CGFloat = 0
}

indirect enum Content {
    case image(CGImage)
    case drawing(shapes: [Shape], labels: [Label], pictures: [Picture], bounds: CGRect)
    case onFabric(UInt32, Content)

    var size: CGSize {
        switch self {
        case .image(let i): return CGSize(width: i.width, height: i.height)
        case .drawing(_, _, _, let b): return b.size
        case .onFabric(_, let c): return c.size
        }
    }

    /// Dessine le contenu ajusté et centré dans `rect`.
    func draw(in ctx: CGContext, rect: CGRect, background: UInt32 = 0xffffff) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(cg(background))
        ctx.fill(rect)
        switch self {
        case .onFabric(let fabric, let c):
            c.draw(in: ctx, rect: rect, background: fabric)
        case .image(let img):
            let s = min(rect.width / CGFloat(img.width), rect.height / CGFloat(img.height))
            let w = CGFloat(img.width) * s, h = CGFloat(img.height) * s
            ctx.interpolationQuality = .high
            ctx.draw(img, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
        case .drawing(let shapes, let labels, let pictures, let b):
            let margin = max(2, min(rect.width, rect.height) * 0.04)
            let inner = rect.insetBy(dx: margin, dy: margin)
            let s = min(inner.width / max(b.width, 1e-9), inner.height / max(b.height, 1e-9))
            var t = CGAffineTransform(translationX: inner.midX, y: inner.midY)
                .scaledBy(x: s, y: s).translatedBy(x: -b.midX, y: -b.midY)
            ctx.clip(to: rect)
            let thin = max(0.5, min(1.4, min(rect.width, rect.height) / 500))
            ctx.setLineWidth(thin)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            for pic in pictures {
                ctx.saveGState()
                ctx.concatenate(pic.transform.concatenating(t))
                ctx.draw(pic.image, in: pic.rect)
                ctx.restoreGState()
            }
            for sh in shapes {
                guard let p = sh.path.copy(using: &t) else { continue }
                ctx.addPath(p)
                if sh.filled {
                    ctx.setFillColor(cg(sh.color))
                    ctx.fillPath(using: .evenOdd)
                } else {
                    ctx.setStrokeColor(cg(sh.color))
                    ctx.setLineWidth(sh.width.map { $0 * s } ?? thin)
                    ctx.strokePath()
                }
            }
            for l in labels where l.height * s > 2 {
                let font = CTFontCreateWithName("Helvetica" as CFString, l.height * s, nil)
                let attr = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: cg(0x1d1d1f)] as CFDictionary
                let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, l.text as CFString, attr)!)
                let o = l.at.applying(t)
                ctx.saveGState()
                ctx.translateBy(x: o.x, y: o.y)
                ctx.rotate(by: l.angle)
                ctx.textMatrix = .identity
                ctx.textPosition = .zero
                CTLineDraw(line, ctx)
                ctx.restoreGState()
            }
        }
    }
}

func cg(_ rgb: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

/// Boîte englobante calculée sur les formes et les textes.
func makeDrawing(_ shapes: [Shape], _ labels: [Label] = [], _ pictures: [Picture] = []) -> Content? {
    var box = CGRect.null
    for s in shapes where !s.path.isEmpty {
        let b = s.path.boundingBoxOfPath
        if b.origin.x.isFinite && b.origin.y.isFinite && b.width.isFinite && b.height.isFinite && abs(b.origin.x) < 1e12 {
            box = box.union(b)
        }
    }
    for p in pictures { box = box.union(p.rect.applying(p.transform)) }
    for l in labels {
        box = box.union(CGRect(x: l.at.x, y: l.at.y, width: l.height * 0.55 * CGFloat(l.text.count), height: l.height))
    }
    if box.isNull || (box.width <= 0 && box.height <= 0) { return nil }
    return .drawing(shapes: shapes, labels: labels, pictures: pictures, bounds: box)
}

func decodeImage(_ data: Data) -> CGImage? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

// MARK: - ZIP (lecture seule, stocké ou deflate)

struct Zip {
    struct Entry { let name: String; let method: Int; let packed: Int; let size: Int; let offset: Int }
    let data: Data
    var entries: [Entry] = []

    init?(_ data: Data) {
        self.data = data
        let n = data.count
        guard n > 22 else { return nil }
        var eocd = -1
        var i = n - 22
        while i >= max(0, n - 22 - 65_535) {
            if data.le32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        var count = data.le16(eocd + 10)
        var p = data.le32(eocd + 16)
        if (p == 0xffffffff || count == 0xffff), eocd >= 20, data.le32(eocd - 20) == 0x07064b50 {
            let z = data.le64(eocd - 12)
            count = data.le64(z + 32)
            p = data.le64(z + 48)
        }
        for _ in 0..<min(count, 100_000) {
            guard p >= 0, p + 46 <= n, data.le32(p) == 0x02014b50 else { break }
            let method = data.le16(p + 10)
            var packed = data.le32(p + 20), size = data.le32(p + 24), off = data.le32(p + 42)
            let nl = data.le16(p + 28), el = data.le16(p + 30), cl = data.le16(p + 32)
            guard p + 46 + nl + el <= n else { break }
            let name = String(decoding: data.slice(p + 46, nl), as: UTF8.self)
            var x = p + 46 + nl
            while x + 4 <= p + 46 + nl + el {
                if data.le16(x) == 1 {
                    var q = x + 4
                    if size == 0xffffffff { size = data.le64(q); q += 8 }
                    if packed == 0xffffffff { packed = data.le64(q); q += 8 }
                    if off == 0xffffffff { off = data.le64(q) }
                }
                x += 4 + data.le16(x + 2)
            }
            entries.append(Entry(name: name, method: method, packed: packed, size: size, offset: off))
            p += 46 + nl + el + cl
        }
    }

    func read(_ e: Entry, limit: Int = 60_000_000) -> Data? {
        guard e.size >= 0, e.size < limit, e.offset >= 0, e.offset + 30 <= data.count else { return nil }
        let start = e.offset + 30 + data.le16(e.offset + 26) + data.le16(e.offset + 28)
        guard e.packed >= 0, start + e.packed <= data.count else { return nil }
        let raw = data.slice(start, e.packed)
        if e.method == 0 { return Data(raw) }
        guard e.method == 8, e.size > 0 else { return nil }
        var out = Data(count: e.size)
        let written = out.withUnsafeMutableBytes { o in
            Data(raw).withUnsafeBytes { i in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size,
                    i.bindMemory(to: UInt8.self).baseAddress!, e.packed, nil, COMPRESSION_ZLIB)
            }
        }
        return written == e.size ? out : nil
    }
}

extension Data {
    /// Octets à partir d'une position relative au début.
    func slice(_ from: Int, _ len: Int) -> Data {
        guard from >= 0, len >= 0, from + len <= count else { return Data() }
        return subdata(in: (startIndex + from)..<(startIndex + from + len))
    }
    func le(_ at: Int, _ bytes: Int) -> Int {
        guard at >= 0, at + bytes <= count else { return 0 }
        var v: UInt64 = 0
        for k in 0..<bytes { v |= UInt64(self[startIndex + at + k]) << (8 * k) }
        return Int(truncatingIfNeeded: v)
    }
    func le16(_ at: Int) -> Int { le(at, 2) }
    func le32(_ at: Int) -> Int { le(at, 4) }
    func le64(_ at: Int) -> Int { le(at, 8) }
}
