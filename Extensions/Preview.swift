import Foundation
import CoreGraphics
import QuickLookUI

@objc(PreviewProvider)
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        guard let content = loadContent(request.fileURL, vector: true) else { throw CocoaError(.fileReadCorruptFile) }
        var size = content.size
        // Images : taille agrandie si petite. Dessins : toile d'environ 1200 points.
        let longest = max(size.width, size.height)
        var target: CGFloat = 1200
        if case .image = content { target = min(max(longest, 640), 1400) }
        size = CGSize(width: max(320, size.width * target / longest), height: max(240, size.height * target / longest))
        let canvas = size
        return QLPreviewReply(contextSize: canvas, isBitmap: false) { ctx, _ in
            content.draw(in: ctx, rect: CGRect(origin: .zero, size: canvas))
        }
    }
}
