import Foundation
import CoreGraphics

/// Broderie : PES/PEC (Brother), DST (Tajima), EXP (Melco), JEF (Janome), VP3 (Pfaff, Husqvarna).
/// Unité des fichiers : 0,1 mm.

/// Palettes des machines, telles que les lit Ink/Stitch (indices à partir de 1).
private let pecPalette: [UInt32] = [
    0x0e1f7c,0x0954a3,0x008777,0x4b6baf,0xed161e,0xd15b00,0x913697,0xe39acb,0x915fac,0x9ed57d,0xe8a900,0xfdba35,0xfeff00,0x70bc1f,0xba9800,0xa8a8a8,
    0x7d6e00,0xffffb2,0x4f5556,0x000000,0x0a3c91,0x770075,0x293133,0x2a1301,0xf6498a,0xb17624,0xfbb5c0,0xfd370f,0xd8d8d8,0x691b8a,0xa7ddc4,0x2484bb,
    0xfdb343,0xfff36b,0xcfa560,0xd15400,0x65ba48,0x134a46,0x878787,0xd8ccc6,0x435607,0xfbb6bf,0xf992bb,0x003822,0xb1aed4,0x6869b0,0xefe3b8,0xf73765,
    0xb54a63,0x122b1a,0xc70055,0xfe9e31,0xa8ddea,0x00673d,0x4e2890,0x2e7e20,0xffb2b2,0xfed911,0x085aa6,0xf0f96f,0xe3f35b,0xff9900,0xfeef8d,0xffb2b2]

private let jefPalette: [UInt32] = [
    0x000000,0xd8d8d8,0xfefe17,0xff6600,0x2f5933,0x237335,0x65c2c7,0xaa5a95,0xf6689f,0xff0000,0xb1704e,0x0a2e84,0xe4c35c,0x481a04,0xab9bc7,0xfbf194,
    0xf999b7,0xfab381,0xc9a37f,0x970533,0xa0b7cb,0x7fc21c,0xd8d8d8,0x889b9b,0x98d6bd,0xb2e1e3,0x368aa0,0x4f83ab,0x386a91,0x071550,0xf999a1,0xf9676a,
    0xe3301f,0xe2a087,0xb59474,0xe4cf98,0xffcb00,0xe1add3,0xc3007d,0x80004a,0x530471,0xb10524,0xcae0c0,0x899856,0x5b9419,0x003114,0x5dae94,0x4bbf8f,
    0x007772,0x595b61,0xffffb2,0xb15818,0xcb8a07,0x986b80,0x98692d,0x4d3418,0x4c330b,0x33200a,0x513997,0x0d207e,0x1e77ac,0xb1dd52,0xf33589,0xde639d,
    0x984160,0x4c5611,0x4c881f,0xe3dd79,0xca891a,0xcba21b,0xff9704,0xfcb257,0xffe504,0xef331f,0x19842d,0x376bae,0xe3c4b4,0xe3ac81]

/// Couleurs de substitution pour DST et EXP, qui n'en enregistrent aucune.
private let genericPalette: [UInt32] = [0x1f2a44, 0xd9342b, 0x1f8a4c, 0x1d6fc4, 0xe89c0c, 0x8a3d9c, 0x0d8a8a, 0x8a5a2b, 0xe05a92, 0x6d7278]

/// Accumule les points dans l'ordre de couture, axe Y vers le haut.
private struct Stitches {
    var blocks: [(color: UInt32?, runs: [[CGPoint]])] = [(nil, [])]
    var run: [CGPoint] = []
    var at = CGPoint.zero
    var count = 0

    mutating func stitch(_ dx: Int, _ dy: Int) {
        if run.isEmpty { run = [at] }
        at.x += CGFloat(dx); at.y += CGFloat(dy)
        run.append(at)
        count += 1
    }
    /// Déplacement sans point (saut ou coupe).
    mutating func jump(_ dx: Int = 0, _ dy: Int = 0) {
        cut()
        at.x += CGFloat(dx); at.y += CGFloat(dy)
    }
    mutating func cut() {
        if run.count > 1 { blocks[blocks.count - 1].runs.append(run) }
        run = []
    }
    mutating func color(_ next: UInt32? = nil) {
        cut()
        blocks.append((next, []))
    }

    /// Fil dessiné en relief : bord sombre, corps, reflet.
    mutating func content() -> Content? {
        cut()
        guard count > 1, count < 2_000_000 else { return nil }
        var shapes: [Shape] = []
        var index = 0, light = false
        for block in blocks where !block.runs.isEmpty {
            let color = block.color ?? genericPalette[index % genericPalette.count]
            index += 1
            light = light || luminance(color) > 0.82
            for r in block.runs {
                // Par petits paquets, pour que les rangées restent lisibles les unes sur les autres.
                for start in stride(from: 0, to: r.count - 1, by: 6) {
                    let path = CGMutablePath()
                    path.addLines(between: Array(r[start...min(start + 6, r.count - 1)]))
                    shapes.append(Shape(path: path, color: mix(color, 0x000000, 0.35), width: 3.6))
                    shapes.append(Shape(path: path, color: color, width: 2.6))
                    shapes.append(Shape(path: path, color: mix(color, 0xffffff, 0.25), width: 0.8))
                }
            }
        }
        // Tissu clair, ou gris moyen quand un fil clair s'y perdrait.
        return makeDrawing(shapes).map { .onFabric(light ? 0x8b8f96 : 0xf1eee8, $0) }
    }
}

private func luminance(_ c: UInt32) -> Double {
    (0.2126 * Double((c >> 16) & 255) + 0.7152 * Double((c >> 8) & 255) + 0.0722 * Double(c & 255)) / 255
}

private func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    var out: UInt32 = 0
    for shift in [16, 8, 0] {
        let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
        out |= UInt32(x + (y - x) * t) << shift
    }
    return out
}

private func signed8(_ b: UInt8) -> Int { Int(Int8(bitPattern: b)) }

// MARK: - PES et PEC

func readPES(_ data: Data) -> Content? {
    let d = [UInt8](data)
    let pec: Int
    if d.starts(with: Array("#PES".utf8)), d.count > 12 { pec = data.le32(8) }
    else if d.starts(with: Array("#PEC".utf8)) { pec = 8 }
    else { return nil }
    guard pec >= 0, pec + 528 < d.count else { return nil }
    let colors = (0..<Int(d[pec + 48]) + 1).map { k -> UInt32 in
        let i = Int(d[pec + 49 + k])
        return (1...pecPalette.count).contains(i) ? pecPalette[i - 1] : 0
    }
    var s = Stitches()
    s.blocks[0].color = colors[0]
    var next = 1, p = pec + 528
    // Une valeur tient sur 7 bits signés, ou 12 quand le bit de poids fort est posé.
    func value() -> (delta: Int, jump: Bool)? {
        guard p < d.count else { return nil }
        let a = Int(d[p]); p += 1
        if a & 0x80 == 0 { return (a >= 0x40 ? a - 0x80 : a, false) }
        guard p < d.count else { return nil }
        let v = ((a & 0x0f) << 8) | Int(d[p]); p += 1
        return (v >= 0x800 ? v - 0x1000 : v, a & 0x30 != 0)
    }
    while p + 1 < d.count {
        if d[p] == 0xff && d[p + 1] == 0x00 { break }
        if d[p] == 0xfe && d[p + 1] == 0xb0 {
            s.color(next < colors.count ? colors[next] : nil)
            next += 1; p += 3
            continue
        }
        guard let x = value(), let y = value() else { break }
        if x.jump || y.jump { s.jump(x.delta, -y.delta) } else { s.stitch(x.delta, -y.delta) }
    }
    return s.content()
}

// MARK: - DST

func readDST(_ data: Data) -> Content? {
    let d = [UInt8](data)
    guard d.count > 515, d.starts(with: Array("LA:".utf8)) else { return nil }
    var s = Stitches()
    var p = 512
    // Chaque bit des trois octets ajoute ou retire 1, 3, 9, 27 ou 81.
    let xBits: [(Int, UInt8, Int)] = [(0, 0x01, 1), (0, 0x02, -1), (0, 0x04, 9), (0, 0x08, -9), (1, 0x01, 3), (1, 0x02, -3),
                                      (1, 0x04, 27), (1, 0x08, -27), (2, 0x04, 81), (2, 0x08, -81)]
    let yBits: [(Int, UInt8, Int)] = [(0, 0x80, 1), (0, 0x40, -1), (0, 0x20, 9), (0, 0x10, -9), (1, 0x80, 3), (1, 0x40, -3),
                                      (1, 0x20, 27), (1, 0x10, -27), (2, 0x20, 81), (2, 0x10, -81)]
    while p + 2 < d.count {
        let flags = d[p + 2]
        if flags == 0xf3 { break }
        var x = 0, y = 0
        for (byte, mask, v) in xBits where d[p + byte] & mask != 0 { x += v }
        for (byte, mask, v) in yBits where d[p + byte] & mask != 0 { y += v }
        p += 3
        if flags & 0xc3 == 0xc3 { s.color(); s.jump(x, y) }
        else if flags & 0x83 == 0x83 { s.jump(x, y) }
        else { s.stitch(x, y) }
    }
    return s.content()
}

// MARK: - EXP

/// Sans en-tête : un fichier texte en .exp (liste de symboles d'Xcode) est écarté.
func readEXP(_ data: Data) -> Content? {
    let d = [UInt8](data)
    guard d.prefix(512).contains(where: { ($0 < 32 && $0 != 9 && $0 != 10 && $0 != 13) || $0 >= 128 }) else { return nil }
    var s = Stitches()
    var p = 0
    while p + 1 < d.count {
        if d[p] != 0x80 {
            s.stitch(signed8(d[p]), signed8(d[p + 1])); p += 2
            continue
        }
        guard p + 3 < d.count else { break }
        let code = d[p + 1], x = signed8(d[p + 2]), y = signed8(d[p + 3])
        p += 4
        switch code {
        case 0x01: s.color(); s.jump(x, y)
        case 0x02: s.stitch(x, y)
        case 0x04: s.jump(x, y)
        case 0x80: s.cut()
        default: return s.content()
        }
    }
    return s.content()
}

// MARK: - JEF

func readJEF(_ data: Data) -> Content? {
    let d = [UInt8](data)
    guard d.count > 120 else { return nil }
    let start = data.le32(0), n = data.le32(24)
    guard n > 0, n < 1000, start >= 116 + 4 * n, start < d.count else { return nil }
    // Indice 0 : arrêt de la machine, sans changement de fil.
    let table = (0..<n).map { k in abs(Int(Int32(truncatingIfNeeded: data.le32(116 + 4 * k)))) }
    func color(_ k: Int) -> UInt32? {
        guard k < table.count, table[k] > 0 else { return nil }
        return jefPalette[(table[k] - 1) % jefPalette.count]
    }
    var s = Stitches()
    s.blocks[0].color = color(0)
    var k = 1, p = start
    while p + 1 < d.count {
        if d[p] != 0x80 {
            s.stitch(signed8(d[p]), signed8(d[p + 1])); p += 2
            continue
        }
        let code = d[p + 1]
        guard code == 0x01 || code == 0x02, p + 3 < d.count else { break }
        let x = signed8(d[p + 2]), y = signed8(d[p + 3])
        p += 4
        if code == 0x02 { s.jump(x, y) }
        else if k < table.count && table[k] == 0 { s.cut(); k += 1 }
        else { s.color(color(k)); k += 1 }
    }
    return s.content()
}

// MARK: - VP3

func readVP3(_ data: Data) -> Content? {
    let d = [UInt8](data)
    guard d.starts(with: Array("%vsm%".utf8)) else { return nil }
    var p = 6
    func be(_ bytes: Int) -> Int {
        guard p >= 0, p + bytes <= d.count else { p = d.count; return 0 }
        var v = 0
        for _ in 0..<bytes { v = v << 8 | Int(d[p]); p += 1 }
        return v
    }
    func coordinate() -> CGFloat { CGFloat(Int32(truncatingIfNeeded: be(4))) / 100 }
    func string() { let n = be(2); p += n }
    string(); p += 7; string(); p += 32
    let cx = coordinate(), cy = coordinate()
    p += 27; string(); p += 24; string()
    let blocks = be(2)
    var s = Stitches()
    for index in 0..<min(blocks, 1000) {
        p += 3
        let length = be(4)
        let end = min(p + length, d.count)
        let x = coordinate(), y = coordinate()
        let entries = be(1); p += 1
        var color: UInt32 = 0
        for _ in 0..<entries { color = UInt32(be(3)); p += 3 }
        p += 2; string(); string(); string()
        p += 18
        if index == 0 { s.blocks[0].color = color } else { s.color(color) }
        s.cut()
        s.at = CGPoint(x: cx + x, y: cy + y)
        // Le premier enregistrement d'un bloc, ou après une coupe, amène l'aiguille : rien n'est cousu.
        var travel = true
        while p + 1 < end {
            if d[p] != 0x80 {
                if travel { s.jump(signed8(d[p]), -signed8(d[p + 1])) } else { s.stitch(signed8(d[p]), -signed8(d[p + 1])) }
                travel = false
                p += 2
                continue
            }
            let code = d[p + 1]
            p += 2
            if code == 0x01 {
                let dx = Int(Int16(truncatingIfNeeded: be(2))), dy = Int(Int16(truncatingIfNeeded: be(2)))
                // Au-delà d'un octet, c'est un déplacement et non un point.
                s.jump(dx, -dy)
                p += 2
            } else if code == 0x03 {
                s.cut()
                travel = true
            }
        }
        p = end
    }
    return s.content()
}
