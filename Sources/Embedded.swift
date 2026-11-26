import Foundation
import CoreGraphics

// Formats qui contiennent déjà une image d'aperçu.

/// 3MF : image du plateau (Bambu Studio, Orca) ou vignette standard.
func read3MF(_ data: Data) -> Content? {
    guard let zip = Zip(data) else { return nil }
    return zipImage(zip, [#"(^|/)plate_1\.png$"#, #"(^|/)plate_\d+\.png$"#, #"thumbnail[^/]*\.(png|jpe?g)$"#])
}

/// CorelDRAW récent (archive ZIP).
func readCDR(_ data: Data) -> Content? {
    guard let zip = Zip(data) else { return nil }
    return zipImage(zip, [#"(^|/)thumbnail\.(png|bmp)$"#, #"(^|/)page1\.(png|bmp)$"#])
}

private func zipImage(_ zip: Zip, _ patterns: [String]) -> Content? {
    for pat in patterns {
        let hits = zip.entries.filter { $0.name.range(of: pat, options: [.regularExpression, .caseInsensitive]) != nil }
        for e in hits.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            if let d = zip.read(e), let img = decodeImage(d) { return .image(img) }
        }
    }
    return nil
}

/// LightBurn .lbrn / .lbrn2 : <Thumbnail Source="base64">.
func readLightBurn(_ data: Data) -> Content? {
    guard let tag = data.range(of: Data("<Thumbnail".utf8)),
          let attr = data.range(of: Data("Source=\"".utf8), in: tag.upperBound..<data.endIndex),
          let end = data.range(of: Data("\"".utf8), in: attr.upperBound..<data.endIndex),
          let png = Data(base64Encoded: data.subdata(in: attr.upperBound..<end.lowerBound), options: .ignoreUnknownCharacters),
          let img = decodeImage(png) else { return nil }
    return .image(img)
}

/// Bibliothèque LightBurn .lbart : mosaïque des premières vignettes.
func readLBArt(_ data: Data) -> Content? {
    let magic = Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
    let iend = Data([0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82])
    var images: [CGImage] = []
    var from = data.startIndex
    while images.count < 16, let a = data.range(of: magic, in: from..<data.endIndex),
          let b = data.range(of: iend, in: a.upperBound..<data.endIndex) {
        if let img = decodeImage(data.subdata(in: a.lowerBound..<b.upperBound)) { images.append(img) }
        from = b.upperBound
    }
    guard !images.isEmpty else { return nil }
    if images.count == 1 { return .image(images[0]) }
    let cols = Int(Double(images.count).squareRoot().rounded(.up))
    let rows = (images.count + cols - 1) / cols
    let cell = 256
    guard let ctx = CGContext(data: nil, width: cols * cell, height: rows * cell, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.setFillColor(cg(0xffffff))
    ctx.fill(CGRect(x: 0, y: 0, width: cols * cell, height: rows * cell))
    for (i, img) in images.enumerated() {
        let r = CGRect(x: (i % cols) * cell, y: (rows - 1 - i / cols) * cell, width: cell, height: cell).insetBy(dx: 8, dy: 8)
        Content.image(img).draw(in: ctx, rect: r)
    }
    return ctx.makeImage().map { .image($0) }
}

/// DWG : aperçu enregistré par le logiciel de CAO (BMP ou PNG). Sans lui, rien.
func readDWG(_ data: Data) -> Content? {
    guard data.count > 0x20, data.slice(0, 2) == Data("AC".utf8) else { return nil }
    let p = data.le32(0x0d)
    let sentinel = Data([0x1f, 0x25, 0x6d, 0x07, 0xd4, 0x36, 0x28, 0x28, 0x9d, 0x57, 0xca, 0x3f, 0x9d, 0x44, 0x10, 0x2b])
    guard p > 0, p + 21 < data.count, data.slice(p, 16) == sentinel else { return nil }
    let n = Int(data[data.startIndex + p + 20])
    for k in 0..<n {
        let r = p + 21 + k * 9
        guard r + 9 <= data.count else { break }
        let code = Int(data[data.startIndex + r])
        let start = data.le32(r + 1), size = data.le32(r + 5)
        guard size > 40, start > 0, start + size <= data.count else { continue }
        if code == 6, let img = decodeImage(data.slice(start, size)) { return .image(img) }
        if code == 2, let img = decodeImage(bmpFromDIB(data.slice(start, size))) { return .image(img) }
    }
    return nil
}

private func bmpFromDIB(_ dib: Data) -> Data {
    let header = dib.le32(0), bits = dib.le16(14)
    var colors = dib.le32(32)
    if colors == 0 && bits <= 8 { colors = 1 << bits }
    var out = Data("BM".utf8)
    for v in [dib.count + 14, 0, 14 + header + colors * 4] {
        for k in 0..<4 { out.append(UInt8((v >> (8 * k)) & 255)) }
    }
    out.append(dib)
    return out
}

/// EPS : miniature XMP, aperçu TIFF (en-tête DOS) ou bitmap EPSI.
func readEPS(_ data: Data) -> Content? {
    if let open = data.range(of: Data("<xmpGImg:image>".utf8)),
       let close = data.range(of: Data("</xmpGImg:image>".utf8), in: open.upperBound..<data.endIndex) {
        // En PostScript, chaque ligne XMP peut être préfixée par « % ».
        let text = String(decoding: data.subdata(in: open.upperBound..<close.lowerBound), as: UTF8.self)
            .replacingOccurrences(of: "&#xA;", with: "").replacingOccurrences(of: "%", with: "")
        if let d = Data(base64Encoded: text, options: .ignoreUnknownCharacters), let img = decodeImage(d) { return .image(img) }
    }
    if data.count > 30, data.le32(0) == 0xc6d3d0c5 {
        let start = data.le32(20), len = data.le32(24)
        if len > 0, let img = decodeImage(data.slice(start, len)) { return .image(img) }
    }
    return readEPSI(data)
}

private func readEPSI(_ data: Data) -> Content? {
    guard let a = data.range(of: Data("%%BeginPreview:".utf8)),
          let b = data.range(of: Data("%%EndPreview".utf8), in: a.upperBound..<data.endIndex) else { return nil }
    let lines = String(decoding: data.subdata(in: a.upperBound..<b.lowerBound), as: UTF8.self)
        .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
    guard let first = lines.first else { return nil }
    let head = first.split(separator: " ").compactMap { Int($0) }
    guard head.count >= 3, head[0] > 0, head[1] > 0, head[0] < 4000, head[1] < 4000, [1, 8].contains(head[2]) else { return nil }
    let w = head[0], h = head[1], depth = head[2]
    var bytes: [UInt8] = []
    var high: UInt8? = nil
    for line in lines.dropFirst() {
        for c in line.utf8 {
            guard let v = UInt8(String(UnicodeScalar(c)), radix: 16) else { continue }
            if let hi = high { bytes.append(hi << 4 | v); high = nil } else { high = v }
        }
    }
    let row = (w * depth + 7) / 8
    guard bytes.count >= row * h else { return nil }
    // EPSI : 0 = blanc, première ligne en bas.
    var gray = [UInt8](repeating: 255, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            let src = y * row
            let v: UInt8 = depth == 8 ? bytes[src + x] : ((bytes[src + x / 8] >> (7 - UInt8(x % 8))) & 1) * 255
            gray[(h - 1 - y) * w + x] = 255 - v
        }
    }
    guard let provider = CGDataProvider(data: Data(gray) as CFData),
          let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
              decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
    return .image(img)
}
