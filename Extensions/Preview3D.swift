import AppKit
import SceneKit
import QuickLookUI

/// Barre espace sur un 3MF ou un GLB : modèle à faire tourner (glisser), zoomer et déplacer.
@objc(Preview3DController)
final class Preview3DController: NSViewController, QLPreviewingController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        preferredContentSize = view.frame.size
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        // Vue étroite (colonne du Finder) : le cadrage se règle sur la largeur.
        for case let v as SCNView in view.subviews {
            v.pointOfView?.camera?.projectionDirection = view.bounds.width < view.bounds.height ? .horizontal : .vertical
        }
    }

    func preparePreviewOfFile(at url: URL) async throws {
        let loaded: (SCNScene?, CGImage?) = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return (nil, nil) }
            if url.pathExtension.lowercased() == "glb" { return (MeshGLB(data)?.scene(), nil) }
            if let mesh = Mesh3MF(data) { return (mesh.scene(), nil) }
            // Sans géométrie lisible : l'image du plateau.
            if case .image(let img)? = read3MF(data) { return (nil, img) }
            return (nil, nil)
        }.value

        let content: NSView
        if let scene = loaded.0 {
            let v = SCNView(frame: view.bounds)
            v.scene = scene
            v.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: false)
            v.allowsCameraControl = true
            v.defaultCameraController.interactionMode = .orbitTurntable
            v.defaultCameraController.target = SCNVector3(0, 0, 0)
            v.antialiasingMode = .multisampling4X
            // Gris clair fixe : les pièces en filament noir restent lisibles, même en mode sombre.
            v.backgroundColor = NSColor(white: 0.80, alpha: 1)
            content = v
        } else if let img = loaded.1 {
            let v = NSImageView(frame: view.bounds)
            v.image = NSImage(cgImage: img, size: .zero)
            v.imageScaling = .scaleProportionallyUpOrDown
            content = v
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        content.autoresizingMask = [.width, .height]
        view.addSubview(content)
        view.needsLayout = true
    }
}
