import Foundation
import CoreGraphics
import ImageIO

// Banc d'essai : render <dossier de sortie> <fichiers...>
@main struct Render {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        for (i, p) in args.dropFirst().enumerated() {
            let start = Date()
            guard let c = loadContent(URL(fileURLWithPath: p), vector: true) else { print("NON", p); continue }
            let ctx = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(in: ctx, rect: CGRect(x: 0, y: 0, width: 600, height: 600))
            let out = URL(fileURLWithPath: args[0]).appendingPathComponent(String(format: "%04d.png", i))
            let d = CGImageDestinationCreateWithURL(out as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
            CGImageDestinationFinalize(d)
            print("OK", out.lastPathComponent, String(format: "%.2fs", -start.timeIntervalSinceNow), p)
        }
    }
}
