import Foundation
import CoreGraphics

/// G-code : vignette intégrée si le slicer en a mis une, sinon tracé des mouvements utiles.
/// Impression 3D (axe E) : vue isométrique de la matière déposée. Laser et fraisage : vue de dessus.
func readGCode(_ data: Data) -> Content? {
    if let img = gcodeThumbnail(data) { return .image(img) }
    let limit = 25_000_000
    let text = String(decoding: data.prefix(limit), as: UTF8.self)

    struct Seg { var a: (Double, Double, Double); var b: (Double, Double, Double); var extrude: Bool; var burn: Bool }
    var segs: [Seg] = []
    var pos = (0.0, 0.0, 0.0), e = 0.0
    var absolute = true, absoluteE = true, unit = 1.0, mode = -1, power = -1.0, laserOff = false
    var anyExtrude = false

    for raw in text.split(whereSeparator: { $0.isNewline }) {
        if segs.count >= 900_000 { break }
        var words: [(UInt8, Double)] = []
        var letter: UInt8 = 0, number = "", inParen = false
        func flush() {
            if letter != 0, let v = Double(number), v.isFinite { words.append((letter, v)) }
            letter = 0; number = ""
        }
        for c in raw.utf8 {
            if c == UInt8(ascii: ";") { break }
            if c == UInt8(ascii: "(") { inParen = true; continue }
            if c == UInt8(ascii: ")") { inParen = false; continue }
            if inParen { continue }
            let u = c >= 97 && c <= 122 ? c - 32 : c
            if u >= 65 && u <= 90 { flush(); letter = u }
            else if c == 32 || c == 9 { continue }
            else { number.append(Character(UnicodeScalar(c))) }
        }
        flush()
        if words.isEmpty { continue }
        func val(_ l: Character) -> Double? { words.first { $0.0 == l.asciiValue! }?.1 }

        var other = false, setPos = false
        for (l, v) in words {
            if l == UInt8(ascii: "G") {
                switch v {
                case 0, 1, 2, 3: mode = Int(v)
                case 20: unit = 25.4
                case 21: unit = 1
                case 90: absolute = true; absoluteE = true
                case 91: absolute = false; absoluteE = false
                case 92: setPos = true
                case 4, 10, 28, 29, 30, 53: other = true
                default: break
                }
            } else if l == UInt8(ascii: "M") {
                if v == 82 { absoluteE = true }
                if v == 83 { absoluteE = false }
                if v == 5 { laserOff = true }
                if v == 3 || v == 4 { laserOff = false }
                if v != 3 && v != 4 && v != 5 { other = true }
            }
        }
        if !other, let s = val("S") { power = s }
        if setPos {
            if let x = val("X") { pos.0 = x * unit }
            if let y = val("Y") { pos.1 = y * unit }
            if let z = val("Z") { pos.2 = z * unit }
            if let v = val("E") { e = v }
            continue
        }
        if other || mode < 0 { continue }
        let x = val("X"), y = val("Y"), z = val("Z"), ev = val("E")
        if x == nil && y == nil && z == nil && ev == nil && val("I") == nil && val("J") == nil { continue }
        var next = pos
        if let x { next.0 = absolute ? x * unit : pos.0 + x * unit }
        if let y { next.1 = absolute ? y * unit : pos.1 + y * unit }
        if let z { next.2 = absolute ? z * unit : pos.2 + z * unit }
        var extrude = false
        if let ev {
            let delta = absoluteE ? ev - e : ev
            e = absoluteE ? ev : e + ev
            extrude = delta > 0 && mode != 0
        }
        let burn = mode != 0 && !laserOff && power != 0
        let moved = next.0 != pos.0 || next.1 != pos.1 || mode >= 2
        if moved && (burn || extrude) {
            if extrude { anyExtrude = true }
            if mode >= 2, val("I") != nil || val("J") != nil || val("R") != nil {
                var cx = pos.0 + (val("I") ?? 0) * unit, cy = pos.1 + (val("J") ?? 0) * unit
                if val("I") == nil && val("J") == nil, let r0 = val("R") {
                    let r = r0 * unit, dx = next.0 - pos.0, dy = next.1 - pos.1, d = hypot(dx, dy)
                    if d > 0 {
                        let h = max(0, r * r - d * d / 4).squareRoot() * ((mode == 2) == (r > 0) ? -1 : 1)
                        cx = pos.0 + dx / 2 - dy / d * h
                        cy = pos.1 + dy / 2 + dx / d * h
                    }
                }
                let rad = hypot(pos.0 - cx, pos.1 - cy)
                let a0 = atan2(pos.1 - cy, pos.0 - cx)
                var sweep = atan2(next.1 - cy, next.0 - cx) - a0
                if mode == 2 { while sweep >= -1e-9 { sweep -= 2 * .pi } } else { while sweep <= 1e-9 { sweep += 2 * .pi } }
                let n = max(2, Int(abs(sweep) / (2 * .pi) * 64))
                var last = pos
                for k in 1...n {
                    let a = a0 + sweep * Double(k) / Double(n)
                    let q = k == n ? next : (cx + rad * cos(a), cy + rad * sin(a), next.2)
                    segs.append(Seg(a: last, b: q, extrude: extrude, burn: burn))
                    last = q
                }
            } else {
                segs.append(Seg(a: pos, b: next, extrude: extrude, burn: burn))
            }
        }
        pos = next
    }

    let path = CGMutablePath()
    func project(_ p: (Double, Double, Double)) -> CGPoint {
        anyExtrude ? CGPoint(x: (p.0 - p.1) * 0.8660254, y: (p.0 + p.1) * 0.5 + p.2) : CGPoint(x: p.0, y: p.1)
    }
    // En impression, on saute la ligne de purge faite avant la première couche.
    var last: CGPoint? = nil
    for s in segs where anyExtrude ? s.extrude : s.burn {
        let a = project(s.a), b = project(s.b)
        if last != a { path.move(to: a) }
        path.addLine(to: b)
        last = b
    }
    return makeDrawing([Shape(path: path, color: anyExtrude ? 0x2b6cb0 : 0x1d1d1f)])
}

/// Vignettes « ; thumbnail begin 300x300 N » (PrusaSlicer, Orca, Cura) : la plus grande.
private func gcodeThumbnail(_ data: Data) -> CGImage? {
    var best: CGImage? = nil
    for chunk in [data.prefix(1_500_000), data.suffix(600_000)] {
        var collecting = false, b64 = ""
        for line in String(decoding: chunk, as: UTF8.self).split(whereSeparator: { $0.isNewline }) {
            if line.first != ";" { continue }
            let t = line.dropFirst().trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("thumbnail") && t.contains(" begin ") { collecting = true; b64 = "" }
            else if t.hasPrefix("thumbnail") && t.hasSuffix(" end") {
                collecting = false
                if let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), let img = decodeImage(d),
                   img.width > (best?.width ?? 0) { best = img }
            } else if collecting && b64.count < 4_000_000 { b64 += t }
        }
    }
    return best
}
