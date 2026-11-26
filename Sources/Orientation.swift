import Foundation
import CoreGraphics

// Les anciens projets n'indiquent pas toujours le sens de la vue : l'image enregistrée
// par LightBurn sert de référence pour choisir le bon.

private let side = 48

/// Carte de l'encre d'un contenu, recadrée sur ce qui est dessiné, sans sa moyenne.
private func inkMap(_ content: Content) -> [Double]? {
    let big = 192
    func bitmap(_ w: Int, _ draw: (CGContext) -> Void) -> [UInt8]? {
        var px = [UInt8](repeating: 255, count: w * w)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: w, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            draw(c)
            return true
        }
        return ok ? px : nil
    }
    guard let full = bitmap(big, { content.draw(in: $0, rect: CGRect(x: 0, y: 0, width: big, height: big)) }) else { return nil }
    var x0 = big, y0 = big, x1 = -1, y1 = -1
    for y in 0..<big {
        for x in 0..<big where full[y * big + x] < 245 {
            x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
        }
    }
    guard x1 > x0, y1 > y0 else { return nil }
    var map = [Double](repeating: 0, count: side * side)
    for y in y0...y1 {
        for x in x0...x1 {
            let ink = full[y * big + x] < 245 ? 1.0 : 0.0
            let row: Int = (y - y0) * side / (y1 - y0 + 1)
            let column: Int = (x - x0) * side / (x1 - x0 + 1)
            map[row * side + column] += ink
        }
    }
    // Lissage : l'image de LightBurn a des traits bien plus épais que les nôtres.
    for _ in 0..<2 {
        let src = map
        for y in 0..<side {
            for x in 0..<side {
                var s = 0.0, n = 0.0
                for j in max(0, y - 1)...min(side - 1, y + 1) {
                    for i in max(0, x - 1)...min(side - 1, x + 1) { s += src[j * side + i]; n += 1 }
                }
                map[y * side + x] = s / n
            }
        }
    }
    let mean = map.reduce(0, +) / Double(map.count)
    let centered = map.map { $0 - mean }
    let norm = centered.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return norm > 1e-9 ? centered.map { $0 / norm } : nil
}

/// Oriente le dessin comme l'image de référence. Rend nil s'il ne lui ressemble vraiment pas :
/// mieux vaut alors montrer l'image de LightBurn qu'un aperçu trompeur.
func matchOrientation(_ drawing: Content, to reference: Content) -> Content? {
    guard case .drawing(let shapes, let labels, let pictures, let b) = drawing,
          let target = inkMap(reference), let own = inkMap(drawing) else { return drawing }
    var best = drawing
    var bestScore = zip(own, target).reduce(0) { $0 + $1.0 * $1.1 } + 0.05   // avantage au sens déclaré
    for (sx, sy) in [(1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)] {
        var flip = CGAffineTransform(scaleX: sx, y: sy)
        let flipped = Content.drawing(
            shapes: shapes.map { Shape(path: $0.path.copy(using: &flip) ?? $0.path, color: $0.color, filled: $0.filled) },
            labels: labels.map { Label(text: $0.text, at: $0.at.applying(flip), height: $0.height, angle: $0.angle) },
            pictures: pictures.map { Picture(image: $0.image, rect: $0.rect, transform: $0.transform.concatenating(flip)) },
            bounds: b.applying(flip))
        guard let map = inkMap(flipped) else { continue }
        let score = zip(map, target).reduce(0) { $0 + $1.0 * $1.1 }
        if score > bestScore { bestScore = score; best = flipped }
    }
    return bestScore > 0.33 ? best : nil
}
