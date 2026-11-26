import Foundation
import SceneKit

// Géométrie complète d'un 3MF (Bambu Studio, Orca, standard), avec les couleurs de filament.

/// Balayage rapide des balises XML : les maillages font parfois des dizaines de Mo.
private func scanTags(_ data: Data, _ body: (_ name: String, _ closing: Bool, _ attr: (String) -> String?) -> Bool) {
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        let b = raw.bindMemory(to: UInt8.self)
        let n = b.count
        var i = 0
        var attrs: [(Range<Int>, Range<Int>)] = []
        while i < n {
            if b[i] != 60 { i += 1; continue }               // <
            i += 1
            let closing = i < n && b[i] == 47
            if closing { i += 1 }
            let s = i
            while i < n && b[i] > 32 && b[i] != 62 && b[i] != 47 { i += 1 }
            let name = String(decoding: UnsafeBufferPointer(rebasing: b[s..<i]), as: UTF8.self)
            attrs.removeAll(keepingCapacity: true)
            while i < n && b[i] != 62 {
                if b[i] <= 32 || b[i] == 47 || b[i] == 63 { i += 1; continue }
                let ks = i
                while i < n && b[i] != 61 && b[i] != 62 { i += 1 }
                if i >= n || b[i] != 61 { break }
                let key = ks..<i
                i += 1
                if i >= n { break }
                let quote = b[i]
                if quote != 34 && quote != 39 { continue }
                i += 1
                let vs = i
                while i < n && b[i] != quote { i += 1 }
                attrs.append((key, vs..<i))
                i += 1
            }
            let go = body(name, closing) { wanted in
                for (k, v) in attrs where k.count == wanted.utf8.count && wanted.utf8.elementsEqual(b[k]) {
                    return String(decoding: UnsafeBufferPointer(rebasing: b[v]), as: UTF8.self)
                }
                return nil
            }
            if !go { return }
        }
    }
}

private struct Triangle { var a: Int32; var b: Int32; var c: Int32; var paint: Int }
private struct Component { var path: String; var id: String; var m: simd_float4x4 }
private struct MeshObject { var vertices: [SIMD3<Float>] = []; var triangles: [Triangle] = []; var components: [Component] = [] }

private func matrix(_ s: String?) -> simd_float4x4 {
    let v = (s ?? "").split(separator: " ").compactMap { Float($0) }
    guard v.count == 12 else { return matrix_identity_float4x4 }
    return simd_float4x4(SIMD4(v[0], v[1], v[2], 0), SIMD4(v[3], v[4], v[5], 0), SIMD4(v[6], v[7], v[8], 0), SIMD4(v[9], v[10], v[11], 1))
}

/// Couleur dominante d'un code « paint_color » (arbre de subdivision, lu depuis la fin). 0 = défaut.
private func paintState(_ s: String) -> Int {
    var nibbles = s.reversed().compactMap { $0.hexDigitValue }.makeIterator()
    var weight: [Int: Double] = [:]
    func node(_ w: Double, _ depth: Int) {
        guard depth < 12, let x = nibbles.next() else { return }
        if x & 3 == 0 {
            var state = x >> 2
            if state == 3 { state = 3 + (nibbles.next() ?? 0) }
            weight[state, default: 0] += w
        } else {
            let children = (x & 3) + 1
            for _ in 0..<children { node(w / Double(children), depth + 1) }
        }
    }
    node(1, 0)
    return weight.max { $0.value < $1.value }?.key ?? 0
}

struct Mesh3MF {
    /// Sommets par couleur, trois par triangle.
    var groups: [UInt32: [SIMD3<Float>]] = [:]

    init?(_ data: Data, maxTriangles: Int = 2_500_000) {
        guard let zip = Zip(data) else { return nil }
        var entries: [String: Zip.Entry] = [:]
        for e in zip.entries { entries["/" + e.name.lowercased()] = e }
        func file(_ path: String) -> Data? {
            entries[(path.hasPrefix("/") ? path : "/" + path).lowercased()].flatMap { zip.read($0, limit: 400_000_000) }
        }

        // Couleurs et affectation des extrudeurs (Bambu / Orca).
        var palette: [UInt32] = []
        if let d = file("Metadata/project_settings.config"),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let list = j["filament_colour"] as? [String] {
            palette = list.map { UInt32($0.dropFirst().prefix(6), radix: 16) ?? 0xb0b0b0 }
        }
        var objectExtruder: [String: Int] = [:], partExtruder: [String: Int] = [:], hidden = Set<String>()
        if let d = file("Metadata/model_settings.config") {
            var object = "", part: String? = nil
            scanTags(d) { name, closing, attr in
                if name == "object" && !closing { object = attr("id") ?? ""; part = nil }
                if name == "part" {
                    part = closing ? nil : attr("id")
                    if !closing, let p = part, let t = attr("subtype"), t != "normal_part" { hidden.insert(object + "/" + p) }
                }
                if name == "metadata", attr("key") == "extruder", let v = attr("value").flatMap({ Int($0) }) {
                    if let p = part { partExtruder[object + "/" + p] = v } else { objectExtruder[object] = v }
                }
                return true
            }
        }

        var cache: [String: [String: MeshObject]] = [:]
        var build: [(String, simd_float4x4)] = []
        var count = 0, tooBig = false
        func load(_ path: String) -> [String: MeshObject] {
            let key = (path.hasPrefix("/") ? path : "/" + path).lowercased()
            if let c = cache[key] { return c }
            var objects: [String: MeshObject] = [:]
            if let d = file(key) {
                var id = "", cur = MeshObject()
                scanTags(d) { name, closing, attr in
                    switch name {
                    case "vertex":
                        cur.vertices.append(SIMD3(Float(attr("x") ?? "") ?? 0, Float(attr("y") ?? "") ?? 0, Float(attr("z") ?? "") ?? 0))
                    case "triangle":
                        if let a = Int32(attr("v1") ?? ""), let b = Int32(attr("v2") ?? ""), let c = Int32(attr("v3") ?? "") {
                            cur.triangles.append(Triangle(a: a, b: b, c: c, paint: attr("paint_color").map(paintState) ?? 0))
                            count += 1
                        }
                    case "object":
                        if closing { objects[id] = cur } else { id = attr("id") ?? ""; cur = MeshObject() }
                    case "component":
                        if !closing { cur.components.append(Component(path: attr("p:path") ?? key, id: attr("objectid") ?? "", m: matrix(attr("transform")))) }
                    case "item":
                        if !closing, attr("printable") != "0", let o = attr("objectid") { build.append((o, matrix(attr("transform")))) }
                    default: break
                    }
                    tooBig = count > maxTriangles
                    return !tooBig
                }
            }
            cache[key] = objects
            return objects
        }

        let root = "/3d/3dmodel.model"
        let top = load(root)
        var emitted = 0
        func emit(_ path: String, _ id: String, _ m: simd_float4x4, _ owner: String, _ extruder: Int, _ depth: Int) {
            guard depth < 8, !tooBig, let o = load(path)[id] else { return }
            for c in o.components {
                let k = owner + "/" + c.id
                if hidden.contains(k) { continue }
                emit(c.path, c.id, m * c.m, owner, partExtruder[k] ?? extruder, depth + 1)
            }
            var byPaint: [Int: [SIMD3<Float>]] = [:]
            let world = o.vertices.map { v -> SIMD3<Float> in
                let p = m * SIMD4(v.x, v.y, v.z, 1)
                return SIMD3(p.x, p.y, p.z)
            }
            for t in o.triangles {
                guard t.a >= 0, t.b >= 0, t.c >= 0, Int(max(t.a, t.b, t.c)) < world.count else { continue }
                emitted += 1
                if emitted > maxTriangles { tooBig = true; return }
                byPaint[t.paint, default: []].append(contentsOf: [world[Int(t.a)], world[Int(t.b)], world[Int(t.c)]])
            }
            for (paint, v) in byPaint {
                let e = paint > 0 ? paint : extruder
                let color: UInt32 = e >= 1 && e <= palette.count ? palette[e - 1] : 0xa9b0b8
                groups[color, default: []].append(contentsOf: v)
            }
        }
        for (id, m) in build {
            emit(root, id, m, id, objectExtruder[id] ?? 1, 0)
        }
        if tooBig || groups.isEmpty || top.isEmpty { return nil }
    }

    func scene() -> SCNScene {
        let scene = SCNScene()
        let model = SCNNode()
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        for v in groups.values { for p in v { lo = simd_min(lo, p); hi = simd_max(hi, p) } }
        let center = (lo + hi) / 2
        for (color, v) in groups {
            var points = [Float](), normals = [Float]()
            points.reserveCapacity(v.count * 3); normals.reserveCapacity(v.count * 3)
            var i = 0
            while i + 2 < v.count {
                var n = simd_cross(v[i + 1] - v[i], v[i + 2] - v[i])
                let len = simd_length(n)
                n = len > 0 ? n / len : SIMD3(0, 0, 1)
                for k in 0..<3 {
                    let p = v[i + k] - center
                    points += [p.x, p.y, p.z]; normals += [n.x, n.y, n.z]
                }
                i += 3
            }
            func source(_ a: [Float], _ s: SCNGeometrySource.Semantic) -> SCNGeometrySource {
                SCNGeometrySource(data: a.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: s, vectorCount: a.count / 3,
                    usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
            }
            let count = points.count / 3
            let indices = (0..<Int32(count)).map { $0 }
            let g = SCNGeometry(sources: [source(points, .vertex), source(normals, .normal)],
                                elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            let mat = SCNMaterial()
            // Un noir pur écraserait le relief : on le relève légèrement.
            func c(_ shift: UInt32) -> CGFloat { max(0.17, CGFloat((color >> shift) & 255) / 255) }
            mat.diffuse.contents = CGColor(srgbRed: c(16), green: c(8), blue: c(0), alpha: 1)
            mat.lightingModel = .blinn
            mat.specular.contents = CGColor(gray: 0.12, alpha: 1)
            mat.isDoubleSided = true
            g.materials = [mat]
            model.addChildNode(SCNNode(geometry: g))
        }
        model.eulerAngles.x = -.pi / 2   // le 3MF a l'axe Z vers le haut
        scene.rootNode.addChildNode(model)

        let radius = CGFloat(max(simd_length(hi - lo) / 2, 1))
        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = Double(radius) / 100
        camera.zFar = Double(radius) * 100
        let eye = SCNNode()
        eye.name = "camera"
        eye.camera = camera
        let d = radius / sin(15 * .pi / 180) * 1.02
        eye.position = SCNVector3(d * 0.45, d * 0.55, d * 0.70)
        eye.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(eye)

        func light(_ type: SCNLight.LightType, _ intensity: CGFloat) -> SCNNode {
            let n = SCNNode(); let l = SCNLight(); l.type = type; l.intensity = intensity; n.light = l; return n
        }
        scene.rootNode.addChildNode(light(.ambient, 420))
        let key = light(.directional, 700)          // suit la caméra
        key.eulerAngles = SCNVector3(-0.35, 0.3, 0)
        eye.addChildNode(key)
        return scene
    }
}
