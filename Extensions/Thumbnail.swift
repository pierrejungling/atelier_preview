import Foundation
import QuickLookThumbnailing

@objc(ThumbnailProvider)
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        guard let content = loadContent(request.fileURL) else {
            // Pas d'aperçu possible : le Finder garde son icône habituelle.
            handler(nil, CocoaError(.fileReadCorruptFile))
            return
        }
        let size = content.size, max = request.maximumSize
        var ratio = size.width / Swift.max(size.height, 1e-9)
        if !ratio.isFinite { ratio = 1 }
        ratio = min(Swift.max(ratio, 0.4), 2.5)
        let box = ratio * max.height > max.width
            ? CGSize(width: max.width, height: max.width / ratio)
            : CGSize(width: max.height * ratio, height: max.height)
        let scale = request.scale
        handler(QLThumbnailReply(contextSize: box, drawing: { ctx -> Bool in
            // Le contexte est déjà à l'échelle de l'écran selon le système : on remplit sa surface réelle.
            let device = ctx.convertToUserSpace(CGSize(width: CGFloat(ctx.width), height: CGFloat(ctx.height)))
            let area = ctx.width > 0 ? CGSize(width: abs(device.width), height: abs(device.height))
                                     : CGSize(width: box.width * scale, height: box.height * scale)
            content.draw(in: ctx, rect: CGRect(origin: .zero, size: area))
            return true
        }), nil)
    }
}
