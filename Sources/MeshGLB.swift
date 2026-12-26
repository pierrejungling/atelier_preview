import Foundation
import AppKit
import SceneKit
import Metal
import simd
import ImageIO

/// Lecture des fichiers glTF binaires (.glb) : géométrie, couleurs de base et textures.
/// Non gérés : compression Draco/Meshopt, buffers externes, accessors « sparse », animations, squelettes.
struct MeshGLB {
    private struct Piece {
        var points: [Float]
        var normals: [Float]
        var uvs: [Float]?
        var indices: [UInt32]
        var color: SIMD4<Float>
        var texture: CGImage?
    }

    private var pieces: [Piece] = []
    private var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
    private var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)

    init?(_ data: Data) {
        guard data.count >= 20 else { return nil }
        func u32(_ o: Int) -> Int { Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }) }
        guard u32(0) == 0x4654_6C67, u32(4) == 2 else { return nil }   // "glTF", version 2
        var json: [String: Any]?
        var bin = Data()
        var off = 12
        let total = min(u32(8), data.count)
        while off + 8 <= total {
            let len = u32(off), type = u32(off + 4)
            let start = off + 8
            guard len >= 0, start + len <= data.count else { break }
            if type == 0x4E4F_534A, json == nil {
                json = (try? JSONSerialization.jsonObject(with: data.subdata(in: start..<start + len))) as? [String: Any]
            } else if type == 0x004E_4942, bin.isEmpty {
                bin = data.subdata(in: start..<start + len)
            }
            off = start + ((len + 3) & ~3)
        }
        guard let doc = json, !bin.isEmpty else { return nil }
        // Géométrie compressée : illisible ici.
        let required = (doc["extensionsRequired"] as? [String]) ?? []
        if required.contains(where: { $0.contains("draco") || $0.contains("meshopt") }) { return nil }

        let accessors = doc["accessors"] as? [[String: Any]] ?? []
        let views = doc["bufferViews"] as? [[String: Any]] ?? []
        let meshes = doc["meshes"] as? [[String: Any]] ?? []
        let nodes = doc["nodes"] as? [[String: Any]] ?? []
        let materials = doc["materials"] as? [[String: Any]] ?? []
        let textures = doc["textures"] as? [[String: Any]] ?? []
        let images = doc["images"] as? [[String: Any]] ?? []

        func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue }

        // Accès à un accessor : (nombre, composantes, valeur(i, k)).
        func accessor(_ index: Int?) -> (count: Int, comps: Int, at: (Int, Int) -> Double)? {
            guard let index, accessors.indices.contains(index) else { return nil }
            let a = accessors[index]
            guard let count = int(a["count"]), count > 0, let ct = int(a["componentType"]),
                  let bv = int(a["bufferView"]), views.indices.contains(bv), (int(views[bv]["buffer"]) ?? 0) == 0 else { return nil }
            let comps: Int
            switch a["type"] as? String {
            case "SCALAR": comps = 1
            case "VEC2": comps = 2
            case "VEC3": comps = 3
            case "VEC4": comps = 4
            default: return nil
            }
            let size: Int
            switch ct {
            case 5120, 5121: size = 1
            case 5122, 5123: size = 2
            case 5125, 5126: size = 4
            default: return nil
            }
            let view = views[bv]
            let base = (int(view["byteOffset"]) ?? 0) + (int(a["byteOffset"]) ?? 0)
            let stride = max(int(view["byteStride"]) ?? 0, comps * size)
            guard base >= 0, base + stride * (count - 1) + comps * size <= bin.count else { return nil }
            let normalized = (a["normalized"] as? Bool) ?? false
            let buffer = bin
            return (count, comps, { i, k in
                let o = base + i * stride + k * size
                return buffer.withUnsafeBytes { raw -> Double in
                    switch ct {
                    case 5120:
                        let v = Double(raw.loadUnaligned(fromByteOffset: o, as: Int8.self))
                        return normalized ? max(v / 127, -1) : v
                    case 5121:
                        let v = Double(raw.loadUnaligned(fromByteOffset: o, as: UInt8.self))
                        return normalized ? v / 255 : v
                    case 5122:
                        let v = Double(raw.loadUnaligned(fromByteOffset: o, as: Int16.self))
                        return normalized ? max(v / 32767, -1) : v
                    case 5123:
                        let v = Double(raw.loadUnaligned(fromByteOffset: o, as: UInt16.self))
                        return normalized ? v / 65535 : v
                    case 5125: return Double(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self))
                    default: return Double(raw.loadUnaligned(fromByteOffset: o, as: Float.self))
                    }
                }
            })
        }

        var imageCache: [Int: CGImage] = [:]
        func image(_ textureIndex: Int?) -> CGImage? {
            guard let ti = textureIndex, textures.indices.contains(ti), let si = int(textures[ti]["source"]),
                  images.indices.contains(si) else { return nil }
            if let c = imageCache[si] { return c }
            guard let bv = int(images[si]["bufferView"]), views.indices.contains(bv) else { return nil }
            let start = int(views[bv]["byteOffset"]) ?? 0, len = int(views[bv]["byteLength"]) ?? 0
            guard start >= 0, len > 0, start + len <= bin.count,
                  let src = CGImageSourceCreateWithData(bin.subdata(in: start..<start + len) as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            imageCache[si] = img
            return img
        }

        var vertexTotal = 0
        func localMatrix(_ n: [String: Any]) -> simd_float4x4 {
            if let m = n["matrix"] as? [NSNumber], m.count == 16 {
                let f = m.map { $0.floatValue }
                return simd_float4x4(columns: (SIMD4(f[0], f[1], f[2], f[3]), SIMD4(f[4], f[5], f[6], f[7]),
                                               SIMD4(f[8], f[9], f[10], f[11]), SIMD4(f[12], f[13], f[14], f[15])))
            }
            var t = SIMD3<Float>(0, 0, 0), s = SIMD3<Float>(1, 1, 1)
            var q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            if let v = n["translation"] as? [NSNumber], v.count == 3 { t = SIMD3(v[0].floatValue, v[1].floatValue, v[2].floatValue) }
            if let v = n["scale"] as? [NSNumber], v.count == 3 { s = SIMD3(v[0].floatValue, v[1].floatValue, v[2].floatValue) }
            if let v = n["rotation"] as? [NSNumber], v.count == 4 { q = simd_quatf(ix: v[0].floatValue, iy: v[1].floatValue, iz: v[2].floatValue, r: v[3].floatValue) }
            var m = simd_float4x4(q)
            m.columns.0 *= s.x; m.columns.1 *= s.y; m.columns.2 *= s.z
            m.columns.3 = SIMD4(t.x, t.y, t.z, 1)
            return m
        }

        func emit(_ prim: [String: Any], _ world: simd_float4x4) {
            guard (int(prim["mode"]) ?? 4) == 4, let attrs = prim["attributes"] as? [String: Any],
                  let pos = accessor(int(attrs["POSITION"])), pos.comps == 3 else { return }
            let n = pos.count
            vertexTotal += n
            guard vertexTotal < 8_000_000 else { return }
            let m3 = simd_float3x3(SIMD3(world.columns.0.x, world.columns.0.y, world.columns.0.z),
                                   SIMD3(world.columns.1.x, world.columns.1.y, world.columns.1.z),
                                   SIMD3(world.columns.2.x, world.columns.2.y, world.columns.2.z))
            let nm = simd_transpose(simd_inverse(m3))
            let nmOK = abs(simd_determinant(m3)) > 1e-12

            var p = [SIMD3<Float>](); p.reserveCapacity(n)
            for i in 0..<n {
                let v = world * SIMD4<Float>(Float(pos.at(i, 0)), Float(pos.at(i, 1)), Float(pos.at(i, 2)), 1)
                p.append(SIMD3(v.x, v.y, v.z))
            }
            var idx = [UInt32]()
            if let ia = accessor(int(prim["indices"])), ia.comps == 1 {
                idx.reserveCapacity(ia.count)
                for i in 0..<ia.count { let v = UInt32(max(0, ia.at(i, 0))); if Int(v) < n { idx.append(v) } else { return } }
            } else {
                idx = (0..<UInt32(n)).map { $0 }
            }
            idx.removeLast(idx.count % 3)
            guard !idx.isEmpty else { return }

            var uv: [Float]?
            if let ua = accessor(int(attrs["TEXCOORD_0"])), ua.comps == 2, ua.count == n {
                var a = [Float](); a.reserveCapacity(n * 2)
                for i in 0..<n { a.append(Float(ua.at(i, 0))); a.append(1 - Float(ua.at(i, 1))) }   // origine en bas dans SceneKit
                uv = a
            }

            var pts = [Float](), nrm = [Float](), uvs = [Float]()
            var outIdx = idx
            if let na = accessor(int(attrs["NORMAL"])), na.comps == 3, na.count == n, nmOK {
                pts.reserveCapacity(n * 3); nrm.reserveCapacity(n * 3)
                for i in 0..<n {
                    let v = nm * SIMD3<Float>(Float(na.at(i, 0)), Float(na.at(i, 1)), Float(na.at(i, 2)))
                    let l = simd_length(v)
                    let d = l > 0 ? v / l : SIMD3<Float>(0, 1, 0)
                    pts += [p[i].x, p[i].y, p[i].z]; nrm += [d.x, d.y, d.z]
                }
                if let uv { uvs = uv }
            } else {
                // Sans normales : facettes, un sommet par angle de triangle.
                outIdx = []
                var j = 0
                while j + 2 < idx.count {
                    let a = Int(idx[j]), b = Int(idx[j + 1]), c = Int(idx[j + 2])
                    var d = simd_cross(p[b] - p[a], p[c] - p[a])
                    let l = simd_length(d)
                    d = l > 0 ? d / l : SIMD3(0, 1, 0)
                    for k in [a, b, c] {
                        pts += [p[k].x, p[k].y, p[k].z]; nrm += [d.x, d.y, d.z]
                        if let uv { uvs += [uv[k * 2], uv[k * 2 + 1]] }
                        outIdx.append(UInt32(outIdx.count))
                    }
                    j += 3
                }
            }
            for v in p { lo = simd_min(lo, v); hi = simd_max(hi, v) }

            var color = SIMD4<Float>(1, 1, 1, 1)
            var texture: CGImage?
            if let mi = int(prim["material"]), materials.indices.contains(mi),
               let pbr = materials[mi]["pbrMetallicRoughness"] as? [String: Any] {
                if let f = pbr["baseColorFactor"] as? [NSNumber], f.count == 4 { color = SIMD4(f[0].floatValue, f[1].floatValue, f[2].floatValue, f[3].floatValue) }
                if let t = pbr["baseColorTexture"] as? [String: Any], (int(t["texCoord"]) ?? 0) == 0, !uvs.isEmpty { texture = image(int(t["index"])) }
            }
            pieces.append(Piece(points: pts, normals: nrm, uvs: texture != nil ? uvs : nil, indices: outIdx, color: color, texture: texture))
        }

        var visits = 0
        func walk(_ index: Int, _ parent: simd_float4x4, _ depth: Int) {
            guard depth < 64, visits < 100_000, nodes.indices.contains(index) else { return }
            visits += 1
            let node = nodes[index]
            let world = parent * localMatrix(node)
            if let mi = int(node["mesh"]), meshes.indices.contains(mi) {
                for prim in meshes[mi]["primitives"] as? [[String: Any]] ?? [] { emit(prim, world) }
            }
            for c in node["children"] as? [NSNumber] ?? [] { walk(c.intValue, world, depth + 1) }
        }
        let scenes = doc["scenes"] as? [[String: Any]] ?? []
        let sceneIndex = int(doc["scene"]) ?? 0
        let roots: [Int]
        if scenes.indices.contains(sceneIndex), let r = scenes[sceneIndex]["nodes"] as? [NSNumber] {
            roots = r.map { $0.intValue }
        } else {
            roots = Array(nodes.indices)   // pas de scène déclarée : on prend tout
        }
        for r in roots { walk(r, matrix_identity_float4x4, 0) }
        if pieces.isEmpty { return nil }
        self = MeshGLB(copying: self)
    }

    private init(copying other: MeshGLB) {
        pieces = other.pieces; lo = other.lo; hi = other.hi
    }

    func scene() -> SCNScene {
        let scene = SCNScene()
        let model = SCNNode()
        let center = (lo + hi) / 2
        for piece in pieces {
            func source(_ a: [Float], _ s: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
                SCNGeometrySource(data: a.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: s, vectorCount: a.count / comps,
                    usesFloatComponents: true, componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0, dataStride: comps * 4)
            }
            var sources = [source(piece.points, .vertex, 3), source(piece.normals, .normal, 3)]
            if let uv = piece.uvs { sources.append(source(uv, .texcoord, 2)) }
            let g = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: piece.indices, primitiveType: .triangles)])
            let mat = SCNMaterial()
            if let tex = piece.texture {
                mat.diffuse.contents = tex
            } else {
                // Un noir pur écraserait le relief : on le relève légèrement.
                func c(_ v: Float) -> CGFloat { max(0.17, CGFloat(v)) }
                mat.diffuse.contents = CGColor(srgbRed: c(piece.color.x), green: c(piece.color.y), blue: c(piece.color.z), alpha: 1)
            }
            mat.lightingModel = .blinn
            mat.specular.contents = CGColor(gray: 0.12, alpha: 1)
            mat.isDoubleSided = true
            g.materials = [mat]
            model.addChildNode(SCNNode(geometry: g))
        }
        model.position = SCNVector3(-center.x, -center.y, -center.z)   // glTF a déjà l'axe Y vers le haut
        scene.rootNode.addChildNode(model)

        let radius = CGFloat(max(simd_length(hi - lo) / 2, 1e-6))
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
    /// Rendu logiciel (rasterisation CPU, tampon de profondeur) : fonctionne dans l'extension de vignettes
    /// sandboxée, où SceneKit/Metal n'est pas fiable.
    func softwareImage(side: Int) -> CGImage? {
        let ss = 2, W = side * ss, H = side * ss
        let center = (lo + hi) / 2
        let radius = max(simd_length(hi - lo) / 2, 1e-6)
        let dist = radius / sin(15 * Float.pi / 180) * 1.02
        let eye = SIMD3<Float>(0.45, 0.55, 0.70) / simd_length(SIMD3<Float>(0.45, 0.55, 0.70)) * dist
        let fwd = simd_normalize(-eye)
        let right = simd_normalize(simd_cross(fwd, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, fwd)
        let focal = Float(H) / 2 / tan(15 * Float.pi / 180)
        let light = simd_normalize(SIMD3<Float>(0.45, 0.8, 0.9))   // lumière près de la caméra, vue du dessus
        var color = [UInt8](repeating: 0, count: W * H * 4)
        for i in 0..<(W * H) { color[i * 4] = 204; color[i * 4 + 1] = 204; color[i * 4 + 2] = 204; color[i * 4 + 3] = 255 }
        var depth = [Float](repeating: .greatestFiniteMagnitude, count: W * H)

        for piece in pieces {
            var base = SIMD3<Float>(piece.color.x, piece.color.y, piece.color.z)
            if let tex = piece.texture, let avg = averageColor(tex) { base = avg }
            base = SIMD3(max(0.17, base.x), max(0.17, base.y), max(0.17, base.z))
            let n = piece.points.count / 3
            var sx = [Float](repeating: 0, count: n), sy = sx, sz = sx
            for k in 0..<n {
                let v = SIMD3<Float>(piece.points[k * 3], piece.points[k * 3 + 1], piece.points[k * 3 + 2]) - center - eye
                let z = simd_dot(v, fwd)
                sz[k] = z
                if z > 1e-4 {
                    sx[k] = Float(W) / 2 + simd_dot(v, right) / z * focal
                    sy[k] = Float(H) / 2 - simd_dot(v, up) / z * focal
                }
            }
            var j = 0
            while j + 2 < piece.indices.count {
                defer { j += 3 }
                let a = Int(piece.indices[j]), b = Int(piece.indices[j + 1]), c = Int(piece.indices[j + 2])
                guard a < n, b < n, c < n, sz[a] > 1e-4, sz[b] > 1e-4, sz[c] > 1e-4 else { continue }
                let nrm = SIMD3<Float>(piece.normals[a * 3] + piece.normals[b * 3] + piece.normals[c * 3],
                                       piece.normals[a * 3 + 1] + piece.normals[b * 3 + 1] + piece.normals[c * 3 + 1],
                                       piece.normals[a * 3 + 2] + piece.normals[b * 3 + 2] + piece.normals[c * 3 + 2])
                var ln = simd_length(nrm) > 1e-9 ? simd_normalize(nrm) : SIMD3<Float>(0, 1, 0)
                let toEye = -fwd
                if simd_dot(ln, toEye) < 0 { ln = -ln }        // double face
                let shade = min(1, 0.45 + 0.65 * max(0, simd_dot(ln, light)))
                let r = UInt8(min(255, base.x * shade * 255))
                let g = UInt8(min(255, base.y * shade * 255)), bl = UInt8(min(255, base.z * shade * 255))

                let x0 = sx[a], y0 = sy[a], x1 = sx[b], y1 = sy[b], x2 = sx[c], y2 = sy[c]
                let area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
                if abs(area) < 1e-9 { continue }
                let minX = max(0, Int(floor(min(x0, x1, x2)))), maxX = min(W - 1, Int(ceil(max(x0, x1, x2))))
                let minY = max(0, Int(floor(min(y0, y1, y2)))), maxY = min(H - 1, Int(ceil(max(y0, y1, y2))))
                if minX > maxX || minY > maxY { continue }
                let iz0 = 1 / sz[a], iz1 = 1 / sz[b], iz2 = 1 / sz[c]
                for y in minY...maxY {
                    let py = Float(y) + 0.5
                    for x in minX...maxX {
                        let px = Float(x) + 0.5
                        let w0 = ((x1 - px) * (y2 - py) - (x2 - px) * (y1 - py)) / area
                        let w1 = ((x2 - px) * (y0 - py) - (x0 - px) * (y2 - py)) / area
                        let w2 = 1 - w0 - w1
                        if w0 < 0 || w1 < 0 || w2 < 0 { continue }
                        let z = 1 / (w0 * iz0 + w1 * iz1 + w2 * iz2)
                        let o = y * W + x
                        if z < depth[o] {
                            depth[o] = z
                            color[o * 4] = r; color[o * 4 + 1] = g; color[o * 4 + 2] = bl
                        }
                    }
                }
            }
        }
        guard let big = CGContext(data: &color, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage(),
              let out = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        out.interpolationQuality = .high
        out.draw(big, in: CGRect(x: 0, y: 0, width: side, height: side))
        return out.makeImage()
    }

    private func averageColor(_ img: CGImage) -> SIMD3<Float>? {
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return SIMD3(Float(px[0]), Float(px[1]), Float(px[2])) / 255
    }
}

/// Vignette d'un .glb : le modèle est rendu hors écran en une image carrée.
func readGLB(_ data: Data) -> Content? {
    guard let mesh = MeshGLB(data), let img = mesh.softwareImage(side: 512) else { return nil }
    return .image(img)
}
