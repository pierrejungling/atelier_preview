import Foundation
import CoreGraphics

// Lecture du DXF ASCII : le tracé seulement (les hachures sont ignorées).

private struct Pair { let code: Int; let value: String }

private struct Entity {
    var type: String
    var pairs: [Pair] = []
    var children: [Entity] = []   // sommets d'une POLYLINE
    func str(_ c: Int) -> String? { pairs.first { $0.code == c }?.value }
    func num(_ c: Int, _ d: Double = 0) -> Double {
        guard let s = str(c), let v = Double(s), v.isFinite else { return d }
        return v
    }
    func int(_ c: Int, _ d: Int = 0) -> Int { str(c).flatMap { Int($0) } ?? d }
    func nums(_ c: Int) -> [Double] { pairs.filter { $0.code == c }.compactMap { Double($0.value) } }
    func pt(_ c: Int = 10) -> CGPoint { CGPoint(x: num(c), y: num(c + 10)) }
}

private struct Block { var base = CGPoint.zero; var entities: [Entity] = [] }

func readDXF(_ data: Data) -> Content? {
    if data.starts(with: Data("AutoCAD Binary DXF".utf8)) { return nil }
    let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })

    var section = "", entities: [Entity] = [], blocks: [String: Block] = [:], layers: [String: Int] = [:]
    var current: Entity? = nil, blockName: String? = nil, block = Block(), polyline: Entity? = nil

    func place(_ e: Entity) {
        if blockName != nil { block.entities.append(e) } else if section == "ENTITIES" { entities.append(e) }
    }
    func finish() {
        guard let e = current else { return }
        current = nil
        switch e.type {
        case "SECTION": section = e.str(2) ?? ""
        case "ENDSEC": section = ""
        case "LAYER": if let n = e.str(2) { layers[n] = abs(e.int(62, 7)) }
        case "BLOCK": blockName = e.str(2) ?? ""; block = Block(base: e.pt(), entities: [])
        case "ENDBLK": if let n = blockName { blocks[n] = block }; blockName = nil
        case "POLYLINE": polyline = e
        case "VERTEX": polyline?.children.append(e)
        case "SEQEND": if let p = polyline { place(p) }; polyline = nil
        default: if section == "ENTITIES" || blockName != nil { place(e) }
        }
    }
    var i = 0
    while i + 1 < lines.count {
        let code = Int(lines[i].trimmingCharacters(in: .whitespaces))
        let value = lines[i + 1].trimmingCharacters(in: .whitespaces)
        i += 2
        guard let c = code else { continue }
        if c == 0 {
            finish()
            current = Entity(type: value)
        } else if current != nil {
            current!.pairs.append(Pair(code: c, value: value))
            // « 2 ENTITIES » suit « 0 SECTION »
            if current!.type == "SECTION" && c == 2 { section = value }
        }
    }
    finish()

    var paths: [UInt32: CGMutablePath] = [:]
    var labels: [Label] = []
    var budget = 600_000

    func color(_ e: Entity, _ inherited: Int) -> Int {
        var c = e.int(62, 256)
        if c == 256 { c = layers[e.str(8) ?? ""] ?? 7 }
        if c == 0 { c = inherited }
        return c
    }
    func rgb(_ aci: Int) -> UInt32 {
        let t: [Int: UInt32] = [1: 0xd70015, 2: 0xb58900, 3: 0x248a3d, 4: 0x007c91, 5: 0x0040dd, 6: 0xad1f8e, 8: 0x666666, 9: 0x8e8e93]
        return t[aci] ?? 0x1d1d1f
    }

    func emit(_ list: [Entity], _ t: CGAffineTransform, _ depth: Int, _ inherited: Int) {
        let model = depth == 0 && list.contains { $0.int(67) == 0 }
        for e in list {
            if budget <= 0 { return }
            if model && e.int(67) == 1 { continue }   // espace papier
            budget -= 1
            let col = color(e, inherited)
            let key = rgb(col)
            if paths[key] == nil { paths[key] = CGMutablePath() }
            let path = paths[key]!
            // Extrusion (0,0,-1) : repère miroir en X.
            let mirrored = e.num(230, 1) < 0 && ["LWPOLYLINE", "POLYLINE", "CIRCLE", "ARC", "INSERT", "SOLID", "TEXT"].contains(e.type)
            let m = mirrored ? CGAffineTransform(scaleX: -1, y: 1).concatenating(t) : t

            func poly(_ pts: [CGPoint]) {
                guard pts.count > 1 else { return }
                path.addLines(between: pts.map { $0.applying(m) })
            }
            func arc(_ c: CGPoint, _ major: CGPoint, _ ratio: Double, _ a0: Double, _ a1: Double) {
                var sweep = a1 - a0
                while sweep <= 1e-9 { sweep += 2 * .pi }
                let n = max(8, Int(sweep / (2 * .pi) * 96))
                poly((0...n).map { k in
                    let a = a0 + sweep * Double(k) / Double(n)
                    let u = cos(a), v = sin(a) * ratio
                    return CGPoint(x: c.x + major.x * u - major.y * v, y: c.y + major.y * u + major.x * v)
                })
            }
            func bulged(_ v: [(CGPoint, Double)], closed: Bool) {
                guard v.count > 1 else { return }
                var pts = [v[0].0]
                let last = closed ? v.count : v.count - 1
                for k in 0..<last {
                    let (p, b) = v[k]
                    let q = v[(k + 1) % v.count].0
                    if abs(b) > 1e-9 {
                        let dx = q.x - p.x, dy = q.y - p.y
                        let d = Double(hypot(dx, dy))
                        if d > 1e-12 {
                            let theta = 4 * atan(b)
                            let f = (1 - b * b) / (4 * b)
                            let c = CGPoint(x: (p.x + q.x) / 2 - dy * f, y: (p.y + q.y) / 2 + dx * f)
                            let r = Double(hypot(p.x - c.x, p.y - c.y))
                            let a0 = atan2(Double(p.y - c.y), Double(p.x - c.x))
                            let n = max(2, Int(abs(theta) / (2 * .pi) * 96))
                            for s in 1..<n {
                                let a = a0 + theta * Double(s) / Double(n)
                                pts.append(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
                            }
                        }
                    }
                    pts.append(q)
                }
                poly(pts)
            }

            switch e.type {
            case "LINE": poly([e.pt(10), e.pt(11)])
            case "CIRCLE": arc(e.pt(), CGPoint(x: e.num(40), y: 0), 1, 0, 2 * .pi)
            case "ARC": arc(e.pt(), CGPoint(x: e.num(40), y: 0), 1, e.num(50) * .pi / 180, e.num(51) * .pi / 180)
            case "ELLIPSE":
                var a0 = e.num(41), a1 = e.num(42, 2 * .pi)
                if e.num(230, 1) < 0 { (a0, a1) = (-a1, -a0) }
                arc(e.pt(), e.pt(11), e.num(40, 1), a0, a1)
            case "LWPOLYLINE":
                var v: [(CGPoint, Double)] = []
                var x = 0.0
                for p in e.pairs {
                    if p.code == 10 { x = Double(p.value) ?? 0 }
                    else if p.code == 20 { v.append((CGPoint(x: x, y: Double(p.value) ?? 0), 0)) }
                    else if p.code == 42, !v.isEmpty { v[v.count - 1].1 = Double(p.value) ?? 0 }
                }
                bulged(v, closed: e.int(70) & 1 == 1)
            case "POLYLINE":
                let flags = e.int(70)
                if flags & (16 | 64) != 0 { break }   // maillages
                bulged(e.children.filter { $0.int(70) & 16 == 0 }.map { ($0.pt(), $0.num(42)) }, closed: flags & 1 == 1)
            case "SPLINE":
                let xs = e.nums(10), ys = e.nums(20), knots = e.nums(40), weights = e.nums(41)
                let ctrl = zip(xs, ys).map { CGPoint(x: $0, y: $1) }
                let degree = e.int(71, 3)
                if ctrl.count > degree, degree > 0, knots.count == ctrl.count + degree + 1 {
                    poly(spline(degree, knots, ctrl, weights.count == ctrl.count ? weights : nil))
                } else {
                    poly(zip(e.nums(11), e.nums(21)).map { CGPoint(x: $0, y: $1) })
                }
            case "SOLID", "TRACE":
                let a = e.pt(10), b = e.pt(11), c = e.pt(12), d = e.pt(13)
                poly([a, b, d, c, a])
            case "3DFACE": poly([e.pt(10), e.pt(11), e.pt(12), e.pt(13), e.pt(10)])
            case "LEADER": poly(zip(e.nums(10), e.nums(20)).map { CGPoint(x: $0, y: $1) })
            case "TEXT", "MTEXT":
                var s = e.pairs.filter { $0.code == 3 || $0.code == 1 }.map { $0.value }.joined()
                s = s.replacingOccurrences(of: #"\\P"#, with: " ", options: .regularExpression)
                    .replacingOccurrences(of: #"\\[A-Za-z][^;\\]*;|[{}]|%%[uUoO]"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: "%%d", with: "°").replacingOccurrences(of: "%%c", with: "Ø")
                if !s.isEmpty && labels.count < 2000 {
                    let o = e.pt().applying(m)
                    let h = CGFloat(e.num(40, 1))
                    let up = CGPoint(x: e.pt().x, y: e.pt().y + h).applying(m)
                    labels.append(Label(text: String(s.prefix(200)), at: o, height: hypot(up.x - o.x, up.y - o.y),
                        angle: CGFloat(e.num(50) * .pi / 180) + atan2(m.b, m.a) * (mirrored ? 0 : 1)))
                }
            case "INSERT", "DIMENSION":
                guard depth < 8, let name = e.str(2), let blk = blocks[name] else { break }
                if e.type == "DIMENSION" { emit(blk.entities, t, depth + 1, col); break }
                let cols = min(max(e.int(70, 1), 1), 50), rows = min(max(e.int(71, 1), 1), 50)
                for cx in 0..<cols {
                    for ry in 0..<rows {
                        let inner = CGAffineTransform(translationX: -blk.base.x, y: -blk.base.y)
                            .concatenating(CGAffineTransform(scaleX: e.num(41, 1), y: e.num(42, 1)))
                            .concatenating(CGAffineTransform(translationX: Double(cx) * e.num(44), y: Double(ry) * e.num(45)))
                            .concatenating(CGAffineTransform(rotationAngle: e.num(50) * .pi / 180))
                            .concatenating(CGAffineTransform(translationX: e.pt().x, y: e.pt().y))
                            .concatenating(m)
                        emit(blk.entities, inner, depth + 1, col)
                    }
                }
            default: break
            }
        }
    }
    emit(entities, .identity, 0, 7)
    return makeDrawing(paths.map { Shape(path: $0.value, color: $0.key) }, labels)
}

/// B-spline rationnelle évaluée par l'algorithme de De Boor.
private func spline(_ p: Int, _ knots: [Double], _ ctrl: [CGPoint], _ weights: [Double]?) -> [CGPoint] {
    var out: [CGPoint] = []
    let n = ctrl.count
    for span in p..<n where knots[span + 1] > knots[span] {
        let steps = p == 1 ? 1 : 12
        for s in 0...steps {
            let u = knots[span] + (knots[span + 1] - knots[span]) * Double(s) / Double(steps)
            var d: [(Double, Double, Double)] = (0...p).map { j in
                let k = span - p + j
                let w = weights?[k] ?? 1
                return (Double(ctrl[k].x) * w, Double(ctrl[k].y) * w, w)
            }
            for r in 1...p {
                for j in stride(from: p, through: r, by: -1) {
                    let lo = knots[j + span - p], hi = knots[j + 1 + span - r]
                    let a = hi > lo ? (u - lo) / (hi - lo) : 0
                    d[j] = ((1 - a) * d[j - 1].0 + a * d[j].0, (1 - a) * d[j - 1].1 + a * d[j].1, (1 - a) * d[j - 1].2 + a * d[j].2)
                }
            }
            if d[p].2 != 0 { out.append(CGPoint(x: d[p].0 / d[p].2, y: d[p].1 / d[p].2)) }
        }
    }
    return out
}
