import SwiftUI
import UIKit
import Vision
import VisionKit
import MarleyCore

/// Fotos de recibo ficam só neste iPhone (pasta do app); a transação guarda apenas o nome do arquivo no campo "receipt".
enum ReceiptStore {
    static var dir: URL {
        let d = LocalStore.appSupport().directory.appendingPathComponent("receipts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func save(_ image: UIImage) -> String? {
        let id = UUID().uuidString
        let scaled = image.scaledDown(maxSide: 1800)
        guard let data = scaled.jpegData(compressionQuality: 0.7) else { return nil }
        do { try data.write(to: dir.appendingPathComponent("\(id).jpg"), options: .atomic); return id } catch { return nil }
    }
    static func load(_ id: String) -> UIImage? { UIImage(contentsOfFile: dir.appendingPathComponent("\(id).jpg").path) }
    static func delete(_ id: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).jpg")) }
}

extension Txn {
    var receiptId: String? { raw["receipt"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
}

extension UIImage {
    func scaledDown(maxSide: CGFloat) -> UIImage {
        let side = max(size.width, size.height)
        guard side > maxSide else { return self }
        let k = maxSide / side
        let target = CGSize(width: size.width * k, height: size.height * k)
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

/// Leitura do texto do recibo no próprio iPhone (Vision). Junta em linhas o que está na mesma altura
/// ("TOTAL TTC" à esquerda e "16,45" à direita viram uma linha só).
enum ReceiptOCR {
    static func lines(from image: UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await withCheckedContinuation { (c: CheckedContinuation<[String], Never>) in
            let req = VNRecognizeTextRequest { r, _ in
                let obs = (r.results as? [VNRecognizedTextObservation]) ?? []
                c.resume(returning: group(obs))
            }
            req.recognitionLevel = .accurate
            req.recognitionLanguages = ["fr-FR", "pt-BR", "en-US"]
            req.usesLanguageCorrection = true
            DispatchQueue.global(qos: .userInitiated).async {
                do { try VNImageRequestHandler(cgImage: cg, orientation: orientation).perform([req]) } catch { c.resume(returning: []) }
            }
        }
    }
    static func group(_ obs: [VNRecognizedTextObservation]) -> [String] {
        var rows: [(midY: CGFloat, height: CGFloat, items: [(x: CGFloat, text: String)])] = []
        for o in obs {
            guard let text = o.topCandidates(1).first?.string else { continue }
            let b = o.boundingBox
            if let i = rows.firstIndex(where: { abs($0.midY - b.midY) < max($0.height, b.height) * 0.5 }) {
                rows[i].items.append((b.minX, text))
            } else {
                rows.append((b.midY, b.height, [(b.minX, text)]))
            }
        }
        // de cima para baixo (no Vision, y cresce para cima), e da esquerda para a direita em cada linha
        return rows.sorted { $0.midY > $1.midY }.map { $0.items.sorted { $0.x < $1.x }.map(\.text).joined(separator: "   ") }
    }
}

extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up; case .down: self = .down; case .left: self = .left; case .right: self = .right
        case .upMirrored: self = .upMirrored; case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored; case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}

/// O scanner de documentos do iOS (recorta e endireita o recibo).
struct DocumentScanner: UIViewControllerRepresentable {
    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }
    let onImage: (UIImage?) -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onImage(scan.pageCount > 0 ? scan.imageOfPage(at: 0) : nil)
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onImage(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onImage(nil) }
    }
}

struct ReceiptViewer: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) { Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 900) }
                .navigationTitle("Recibo").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}
