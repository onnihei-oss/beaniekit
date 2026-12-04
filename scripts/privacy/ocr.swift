// OCR every image given on the command line with macOS Vision; prints path, size, line count and the text.
// swiftc -O -o ocr scripts/privacy/ocr.swift && ./ocr $(find TREE -name '*.png' -o -name '*.icns')
import AppKit
import Vision

for path in CommandLine.arguments.dropFirst() {
    guard let image = NSImage(contentsOfFile: path) else { print("\(path)\tUNREADABLE"); continue }
    // Use the largest representation (icns holds several sizes).
    var best: CGImage?
    for rep in image.representations {
        var rect = CGRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
           cg.width * cg.height > (best.map { $0.width * $0.height } ?? 0) { best = cg }
    }
    guard let cg = best else { print("\(path)\tNO-CGIMAGE"); continue }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.minimumTextHeight = 0
    try? VNImageRequestHandler(cgImage: cg).perform([request])
    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    print("\(path)\t\(cg.width)x\(cg.height)\t\(lines.count)\t\(lines.joined(separator: " | "))")
}
