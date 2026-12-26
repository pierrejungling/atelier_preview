import Foundation

/// `vector` : pour la barre espace, LightBurn est redessiné depuis ses tracés.
/// Les vignettes gardent l'image enregistrée par LightBurn, immédiate et fidèle.
func loadContent(_ url: URL, vector: Bool = false) -> Content? {
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty, data.count < 400_000_000 else { return nil }
    switch url.pathExtension.lowercased() {
    case "dxf": return readDXF(data)
    case "3mf": return read3MF(data)
    case "glb": return readGLB(data)
    case "lbrn", "lbrn2":
        let saved = readLightBurn(data)
        guard vector, let drawing = readLightBurnVector(data) else { return saved }
        guard let saved else { return drawing }
        return matchOrientation(drawing, to: saved) ?? saved
    case "lbart": return readLBArt(data)
    case "gcode", "gc", "nc", "ngc": return readGCode(data)
    case "dwg": return readDWG(data)
    case "eps": return readEPS(data)
    case "cdr": return readCDR(data)
    case "pes", "pec": return readPES(data)
    case "dst": return readDST(data)
    case "exp": return readEXP(data)
    case "jef": return readJEF(data)
    case "vp3": return readVP3(data)
    default: return nil
    }
}
