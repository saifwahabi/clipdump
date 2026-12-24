import Foundation
import AppKit
import PDFKit
import Vision

let imageExts: Set<String> = [
    ".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".bmp", ".tiff"
]

let pdfExts: Set<String> = [".pdf"]

let binaryExts: Set<String> = [
    ".ico", ".icns",
    ".zip", ".gz", ".tar", ".rar", ".7z", ".bz2", ".xz",
    ".exe", ".dll", ".so", ".dylib", ".bin", ".o", ".a", ".class",
    ".woff", ".woff2", ".ttf", ".otf", ".eot",
    ".mp3", ".mp4", ".wav", ".ogg", ".webm", ".mov", ".avi",
    ".sqlite", ".db"
]

func isImageFile(_ url: URL) -> Bool {
    return imageExts.contains("." + url.pathExtension.lowercased())
}

func isPDFFile(_ url: URL) -> Bool {
    return pdfExts.contains("." + url.pathExtension.lowercased())
}

func recognizeTextFromCGImage(_ cgImage: CGImage) -> String {
    guard #available(macOS 10.15, *) else { return "" }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n")
    } catch {
        return ""
    }
}

func extractImageOCRText(from url: URL) -> String {
    guard let img = NSImage(contentsOf: url) else { return "" }
    var rect = CGRect(origin: .zero, size: img.size)
    guard let cgImage = img.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return "" }
    return recognizeTextFromCGImage(cgImage)
}

func imageMetadataAndPNGData(for url: URL) -> (pngData: Data?, dimensions: String) {
    guard let img = NSImage(contentsOf: url) else { return (nil, "") }
    let rep = img.representations.first
    let w = (rep?.pixelsWide ?? 0) > 0 ? rep!.pixelsWide : Int(img.size.width)
    let h = (rep?.pixelsHigh ?? 0) > 0 ? rep!.pixelsHigh : Int(img.size.height)
    let dimStr = (w > 0 && h > 0) ? "\(w)x\(h)" : ""

    if url.pathExtension.lowercased() == "png", let raw = try? Data(contentsOf: url) {
        return (raw, dimStr)
    }
    if let tiff = img.tiffRepresentation,
       let bitmap = NSBitmapImageRep(data: tiff),
       let png = bitmap.representation(using: .png, properties: [:]) {
        return (png, dimStr)
    }
    return (try? Data(contentsOf: url), dimStr)
}

func extractPDFText(from url: URL, pageRange: ClosedRange<Int>? = nil) -> (text: String, pageCount: Int, usedOCR: Bool) {
    guard let doc = PDFDocument(url: url) else {
        return ("[UNREADABLE PDF]", 0, false)
    }
    let totalPages = doc.pageCount
    guard totalPages > 0 else { return ("[EMPTY PDF]", 0, false) }

    let startPage = max(1, pageRange?.lowerBound ?? 1)
    let endPage = min(totalPages, pageRange?.upperBound ?? totalPages)
    guard startPage <= endPage else { return ("", totalPages, false) }

    var sections: [String] = []
    var ocrPages = 0
    var usedOCR = false

    for pNum in startPage...endPage {
        guard let page = doc.page(at: pNum - 1) else { continue }
        var pageText = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if pageText.isEmpty && ocrPages < 25 {
            let thumb = page.thumbnail(of: NSSize(width: 1600, height: 2200), for: .mediaBox)
            var rect = CGRect(origin: .zero, size: thumb.size)
            if let cgImage = thumb.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
                let ocr = recognizeTextFromCGImage(cgImage).trimmingCharacters(in: .whitespacesAndNewlines)
                if !ocr.isEmpty {
                    pageText = ocr
                    usedOCR = true
                }
            }
            ocrPages += 1
        }

        if totalPages > 1 {
            sections.append("--- Page \(pNum)/\(totalPages) ---\n\(pageText.isEmpty ? "[no text on page]" : pageText)")
        } else {
            sections.append(pageText.isEmpty ? "[no selectable text in PDF]" : pageText)
        }
    }

    return (sections.joined(separator: "\n\n"), totalPages, usedOCR)
}

func makeImagePasteboardItem(for url: URL) -> NSPasteboardItem {
    let item = NSPasteboardItem()
    item.setString(url.absoluteString, forType: .fileURL)
    let info = imageMetadataAndPNGData(for: url)
    if let png = info.pngData {
        item.setData(png, forType: .png)
    }
    return item
}

func writeDumpToPasteboard(text: String?, imageURLs: [URL]) {
    let pb = NSPasteboard.general
    pb.clearContents()

    let cleanText = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if cleanText.isEmpty && !imageURLs.isEmpty {
        if imageURLs.count == 1, let first = imageURLs.first {
            pb.writeObjects([makeImagePasteboardItem(for: first)])
        } else {
            pb.writeObjects(imageURLs.map { $0 as NSURL })
        }
        return
    }

    if !cleanText.isEmpty && imageURLs.isEmpty {
        pb.setString(cleanText, forType: .string)
        pb.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
        return
    }

    if !cleanText.isEmpty && !imageURLs.isEmpty {
        let textItem = NSPasteboardItem()
        textItem.setString(cleanText, forType: .string)
        textItem.setString("dump-src", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        var objects: [NSPasteboardWriting] = [textItem]
        if imageURLs.count == 1, let first = imageURLs.first {
            objects.append(makeImagePasteboardItem(for: first))
        } else {
            objects.append(contentsOf: imageURLs.map { $0 as NSURL })
        }
        pb.writeObjects(objects)
    }
}
