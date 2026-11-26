import Foundation
import CoreGraphics
import CoreText

// Redessine un projet LightBurn à partir de ses tracés (net à toute taille).

private let layerColors: [UInt32] = [
    0x000000, 0x0000ff, 0xff0000, 0x00c000, 0xb0b000, 0xff8000, 0x00b8b8, 0xff00ff, 0x909090, 0x0000a0,
    0xa00000, 0x00a000, 0xa0a000, 0xc08000, 0x00a0ff, 0xa000a0, 0x808080, 0x7d87b9, 0xbb7784, 0x4a6fe3,
    0xd33f6a, 0x5cb85c, 0xd99a66, 0xe08fc0, 0xfa6ec4, 0x500a78, 0xb45a00, 0x004754, 0x4fcf55, 0xd9b030,
    0xf36926, 0x0c96d9]

private struct Vertex {
    var p: CGPoint
    var out: CGPoint?   // c0
    var inn: CGPoint?   // c1
}

private func children(_ e: XMLElement, _ name: String) -> [XMLElement] { e.elements(forName: name) }
private func str(_ e: XMLElement, _ a: String) -> String? { e.attribute(forName: a)?.stringValue }
private func num(_ e: XMLElement, _ a: String, _ d: Double = 0) -> Double { str(e, a).flatMap { Double($0) } ?? d }

private func transform(_ e: XMLElement) -> CGAffineTransform {
    let v = (children(e, "XForm").first?.stringValue ?? "").split(separator: " ").compactMap { Double($0) }
    guard v.count == 6 else { return .identity }
    return CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
}

/// « V12 34c0x1c1x25.9c1y11.6 » : un contrôle n'existe que si son y est écrit.
private func vertices(_ s: String) -> [Vertex] {
    s.split(separator: "V").map { chunk in
        var values: [String: Double] = [:], key = "x", buf = ""
        var xy: [Double] = []
        func flush() {
            if let v = Double(buf) { if key == "x" { xy.append(v) } else { values[key] = v } }
            buf = ""
        }
        let c = Array(chunk.utf8)
        var i = 0
        while i < c.count {
            if c[i] == UInt8(ascii: "c"), i + 2 < c.count {
                flush(); key = String(decoding: c[i...(i + 2)], as: UTF8.self); i += 3; continue
            }
            if c[i] == 32 { flush() } else if c[i] == UInt8(ascii: "S") { flush(); key = "S" }
            else { buf.append(Character(UnicodeScalar(c[i]))) }
            i += 1
        }
        flush()
        func ctrl(_ n: String) -> CGPoint? {
            if let x = values[n + "x"], let y = values[n + "y"] { return CGPoint(x: x, y: y) }
            return nil
        }
        return Vertex(p: CGPoint(x: xy.first ?? 0, y: xy.count > 1 ? xy[1] : 0), out: ctrl("c0"), inn: ctrl("c1"))
    }
}

/// « L0 1B1 2… » ou « LineClosed ».
private func buildPath(_ v: [Vertex], _ prims: String) -> CGPath {
    let path = CGMutablePath()
    guard v.count > 1 else { return path }
    if prims.hasPrefix("Line") {
        path.addLines(between: v.map { $0.p })
        if prims.contains("Closed") { path.closeSubpath() }
        return path
    }
    var last = -1, start = -1
    var kind: Character = " ", numbers: [Int] = [], buf = ""
    func segment() {
        if let n = Int(buf) { numbers.append(n) }
        buf = ""
        defer { numbers = [] }
        guard numbers.count == 2, v.indices.contains(numbers[0]), v.indices.contains(numbers[1]) else { return }
        let a = numbers[0], b = numbers[1]
        if a != last { path.move(to: v[a].p); start = a }
        if kind == "B" { path.addCurve(to: v[b].p, control1: v[a].out ?? v[a].p, control2: v[b].inn ?? v[b].p) }
        else { path.addLine(to: v[b].p) }
        last = b
        if b == start { path.closeSubpath(); last = -1 }
    }
    for ch in prims {
        if ch == "L" || ch == "B" { segment(); kind = ch }
        else if ch == " " { if let n = Int(buf) { numbers.append(n) }; buf = "" }
        else { buf.append(ch) }
    }
    segment()
    return path
}

func readLightBurnVector(_ data: Data) -> Content? {
    guard data.count < 80_000_000, let doc = try? XMLDocument(data: data, options: []), let root = doc.rootElement() else { return nil }

    var fillLayers = Set<Int>(), cutLayers = Set<Int>()
    for setting in children(root, "CutSetting") + children(root, "CutSetting_Img") {
        guard let index = children(setting, "index").first.flatMap({ str($0, "Value") }).flatMap({ Int($0) }) else { continue }
        let type = str(setting, "type") ?? ""
        if type.hasPrefix("Scan") { fillLayers.insert(index) }
        if type.contains("Cut") { cutLayers.insert(index) }
    }

    // Les copies d'un même tracé ne répètent pas leurs listes : elles citent VertID et PrimID.
    var vertLists: [String: [Vertex]] = [:], primLists: [String: String] = [:]
    func ownVertices(_ e: XMLElement) -> [Vertex]? {
        if let list = children(e, "VertList").first?.stringValue { return vertices(list) }
        let old = children(e, "V")          // ancien format .lbrn
        if old.isEmpty { return nil }
        return old.map { n in
            Vertex(p: CGPoint(x: num(n, "vx"), y: num(n, "vy")),
                   out: str(n, "c0x") != nil && str(n, "c0y") != nil ? CGPoint(x: num(n, "c0x"), y: num(n, "c0y")) : nil,
                   inn: str(n, "c1x") != nil && str(n, "c1y") != nil ? CGPoint(x: num(n, "c1x"), y: num(n, "c1y")) : nil)
        }
    }
    func ownPrims(_ e: XMLElement) -> String? {
        if let list = children(e, "PrimList").first?.stringValue { return list }
        let old = children(e, "P")
        if old.isEmpty { return nil }
        return old.map { "\(str($0, "T") ?? "L")\(str($0, "p0") ?? "0") \(str($0, "p1") ?? "0")" }.joined()
    }
    // Une image répétée n'est enregistrée qu'une fois, repérée par SourceHash.
    var images: [String: String] = [:]
    func collect(_ e: XMLElement, _ depth: Int) {
        guard depth < 60 else { return }
        if str(e, "Type") == "Bitmap", let id = str(e, "SourceHash"), id != "0", let d = str(e, "Data") { images[id] = d }
        if let id = str(e, "VertID"), vertLists[id] == nil, let v = ownVertices(e) { vertLists[id] = v }
        if let id = str(e, "PrimID"), primLists[id] == nil, let p = ownPrims(e) { primLists[id] = p }
        for c in e.children ?? [] {
            if let x = c as? XMLElement, ["Shape", "Children", "BackupPath"].contains(x.name ?? "") { collect(x, depth + 1) }
        }
    }
    collect(root, 0)
    func geometry(_ e: XMLElement) -> CGPath? {
        guard let verts = ownVertices(e) ?? str(e, "VertID").flatMap({ vertLists[$0] }),
              let prims = ownPrims(e) ?? str(e, "PrimID").flatMap({ primLists[$0] }) else { return nil }
        return buildPath(verts, prims)
    }

    var strokes: [Int: CGMutablePath] = [:], fills: [Int: CGMutablePath] = [:]
    var pictures: [Picture] = [], labels: [Label] = []
    var count = 0, missing = 0

    func add(_ path: CGPath, _ layer: Int, _ t: CGAffineTransform) {
        var m = t
        guard let moved = path.copy(using: &m) else { return }
        if fillLayers.contains(layer) {
            if fills[layer] == nil { fills[layer] = CGMutablePath() }
            fills[layer]!.addPath(moved)
            if !cutLayers.contains(layer) { return }
        }
        if strokes[layer] == nil { strokes[layer] = CGMutablePath() }
        strokes[layer]!.addPath(moved)
    }

    func walk(_ e: XMLElement, _ parent: CGAffineTransform, _ depth: Int) {
        count += 1
        guard depth < 40, count < 200_000 else { return }
        let local = transform(e)
        let t = local.concatenating(parent)
        let layer = Int(num(e, "CutIndex"))
        switch str(e, "Type") ?? "" {
        case "Group":
            for c in children(e, "Children").first.map({ children($0, "Shape") }) ?? [] { walk(c, t, depth + 1) }
        case "Path":
            if let p = geometry(e) { add(p, layer, t) } else { missing += 1 }
        case "Rect":
            let w = num(e, "W"), h = num(e, "H"), r = max(0, min(num(e, "Cr"), min(w, h) / 2))
            let box = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
            add(r > 0 ? CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil) : CGPath(rect: box, transform: nil), layer, t)
        case "Ellipse":
            let rx = num(e, "Rx"), ry = num(e, "Ry")
            add(CGPath(ellipseIn: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry), transform: nil), layer, t)
        case "Polygon":
            let n = max(3, min(Int(num(e, "N", 6)), 200)), rx = num(e, "Rx"), ry = num(e, "Ry")
            let p = CGMutablePath()
            p.addLines(between: (0..<n).map { k in
                let a = 2 * Double.pi * Double(k) / Double(n)
                return CGPoint(x: rx * cos(a), y: ry * sin(a))
            })
            p.closeSubpath()
            add(p, layer, t)
        case "Text":
            // LightBurn enregistre les contours du texte dans BackupPath, avec sa propre position.
            if let backup = children(e, "BackupPath").first {
                if str(backup, "Type") == "Path", let p = geometry(backup) { add(p, Int(num(backup, "CutIndex", Double(layer))), transform(backup).concatenating(view)) }
                else { walk(backup, view, depth + 1) }
            } else if let s = str(e, "Str"), !s.isEmpty {
                let h = num(e, "H", 10)
                labels.append(Label(text: s, at: CGPoint(x: -h * 0.28 * Double(s.count), y: -h / 2).applying(t),
                                    height: h * hypot(t.c, t.d), angle: atan2(t.b, t.a)))
            }
        case "Bitmap":
            let w = num(e, "W"), h = num(e, "H")
            if let b64 = str(e, "Data") ?? str(e, "SourceHash").flatMap({ images[$0] }), let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), let img = decodeImage(d) {
                // Dans le repère LightBurn, la première ligne de l'image est du côté des Y négatifs.
                pictures.append(Picture(image: img, rect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h),
                                        transform: CGAffineTransform(scaleX: 1, y: -1).concatenating(t)))
            } else { missing += 1 }
        case "QrCode", "BarCode":
            let w = num(e, "W"), h = num(e, "H")
            add(CGPath(rect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), transform: nil), layer, t)
        case "VirtualArray": missing += 1
        default: break
        }
    }

    // Même orientation que dans LightBurn quand l'origine de la machine retourne un axe.
    let view = CGAffineTransform(scaleX: str(root, "MirrorX") == "True" ? -1 : 1, y: str(root, "MirrorY") == "True" ? -1 : 1)
    for shape in children(root, "Shape") { walk(shape, view, 0) }
    // Un tracé introuvable donnerait un aperçu trompeur : on garde alors l'image de LightBurn.
    if missing > 0 { return nil }

    func color(_ i: Int) -> UInt32 { layerColors.indices.contains(i) ? layerColors[i] : 0 }
    var shapes = fills.keys.sorted().map { Shape(path: fills[$0]!, color: color($0), filled: true) }
    shapes += strokes.keys.sorted().map { Shape(path: strokes[$0]!, color: color($0)) }
    return makeDrawing(shapes, labels, pictures)
}
