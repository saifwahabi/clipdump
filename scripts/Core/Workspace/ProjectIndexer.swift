import Foundation
import AppKit

enum ItemKind: Int {
    case directory = 0 // Folders strictly on top
    case file = 1
    case tag = 2
}

struct IndexedItem {
    let kind: ItemKind
    let label: String
    let relPaths: [String]
    let ext: String
}

final class ProjectIndexer {
    var root: URL
    var docsFolderName: String
    var docsDir: URL { root.appendingPathComponent(docsFolderName) }
    var allFileSizes: [String: Int] = [:]
    var explicitTags: [String: Set<String>] = [:]
    var indexedItems: [IndexedItem] = []

    init(root: URL, docsFolderName: String? = nil, deferIndex: Bool = false) {
        self.root = root
        self.docsFolderName = sanitizeDocsFolder(docsFolderName ?? WorkspaceStore.shared.effectiveSettings(for: root).docsFolderName)
        if !deferIndex {
            reindex()
        }
    }

    private let indexQueue = DispatchQueue(label: "clipboard-router.indexer", qos: .userInitiated)

    func updateRoot(_ newRoot: URL) {
        self.root = newRoot
        self.docsFolderName = WorkspaceStore.shared.effectiveSettings(for: newRoot).docsFolderName
        reindex()
    }

    func updateRootAsync(_ newRoot: URL, completion: (() -> Void)? = nil) {
        self.root = newRoot
        self.docsFolderName = WorkspaceStore.shared.effectiveSettings(for: newRoot).docsFolderName
        self.allFileSizes.removeAll()
        self.explicitTags.removeAll()
        self.indexedItems.removeAll()
        reindexAsync(completion: completion)
    }

    func reindexAsync(completion: (() -> Void)? = nil) {
        let targetRoot = self.root
        let targetDocs = self.docsFolderName
        indexQueue.async { [weak self] in
            let temp = ProjectIndexer(root: targetRoot, docsFolderName: targetDocs)
            DispatchQueue.main.async {
                guard let self = self, self.root == targetRoot else { return }
                self.allFileSizes = temp.allFileSizes
                self.explicitTags = temp.explicitTags
                self.indexedItems = temp.indexedItems
                completion?()
            }
        }
    }

    func reindex() {
        explicitTags.removeAll()
        allFileSizes.removeAll()
        indexedItems.removeAll()

        var dirMap: [String: Set<String>] = [:]
        var discoveredFiles: [(rel: String, url: URL)] = []

        if let gitFiles = listGitProjectFiles(root: root) {
            for rel in gitFiles where !rel.isEmpty {
                let parts = rel.components(separatedBy: "/")
                if parts.contains(where: { prunedDirectories.contains($0) }) { continue }
                let fileURL = root.appendingPathComponent(rel)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue {
                    discoveredFiles.append((rel, fileURL))
                }
            }
        } else {
            let rootPath = root.standardizedFileURL.path
            let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]
            )
            while let fileURL = enumerator?.nextObject() as? URL {
                let rel = fileURL.standardizedFileURL.path.replacingOccurrences(of: rootPath + "/", with: "")
                let parts = rel.components(separatedBy: "/")
                if parts.contains(where: { prunedDirectories.contains($0) }) {
                    enumerator?.skipDescendants()
                    continue
                }
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue {
                    discoveredFiles.append((rel, fileURL))
                }
            }
        }

        for (rel, fileURL) in discoveredFiles {
            let ext = fileURL.pathExtension.lowercased()
            guard !binaryExts.contains("." + ext) else { continue }
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 500
            allFileSizes[rel] = size

            indexedItems.append(IndexedItem(
                kind: .file,
                label: rel,
                relPaths: [rel],
                ext: ext
            ))

            let parts = rel.components(separatedBy: "/")
            if parts.count > 1 {
                for i in 1..<parts.count {
                    let dirLevel = parts[0..<i].joined(separator: "/") + "/"
                    dirMap[dirLevel, default: []].insert(rel)
                }
            }
        }

        let rootPath = root.standardizedFileURL.path
        if FileManager.default.fileExists(atPath: docsDir.path) {
            let docEnum = FileManager.default.enumerator(at: docsDir, includingPropertiesForKeys: nil)
            let bulletTagRegex = try! NSRegularExpression(pattern: #"^[-*]\s+`?([^`\s#]+)`?(.*)$"#)
            let tagTokenRegex = try! NSRegularExpression(pattern: #"#([A-Za-z0-9_-]+)"#)

            while let docURL = docEnum?.nextObject() as? URL {
                if docURL.pathExtension.lowercased() == "md",
                   let content = try? String(contentsOf: docURL, encoding: .utf8) {
                    let rel = docURL.path.replacingOccurrences(of: rootPath + "/", with: "")
                    let docTag = docURL.deletingPathExtension().lastPathComponent
                    explicitTags[docTag, default: []].insert(rel)

                    for line in content.components(separatedBy: "\n") {
                        let ns = line as NSString
                        if let mb = bulletTagRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                            let targetPath = ns.substring(with: mb.range(at: 1))
                            let rest = ns.substring(with: mb.range(at: 2))
                            let tm = tagTokenRegex.matches(in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
                            for t in tm {
                                let tagKey = (rest as NSString).substring(with: t.range(at: 1)).lowercased()
                                explicitTags[tagKey, default: []].insert(targetPath)
                            }
                        }
                    }
                }
            }
        }

        for (dirPath, files) in dirMap.sorted(by: { $0.key < $1.key }) {
            indexedItems.append(IndexedItem(
                kind: .directory,
                label: dirPath,
                relPaths: Array(files).sorted(),
                ext: "folder"
            ))
        }

        for (tag, files) in explicitTags.sorted(by: { $0.key < $1.key }) {
            let validFiles = files.filter { allFileSizes[$0] != nil }
            guard !validFiles.isEmpty else { continue }
            indexedItems.append(IndexedItem(
                kind: .tag,
                label: "#\(tag)",
                relPaths: Array(validFiles).sorted(),
                ext: "tag"
            ))
        }
    }

    func filter(query: String) -> [IndexedItem] {
        let q = query.trimmingCharacters(in: CharacterSet.whitespaces).lowercased()
        if q.isEmpty {
            return indexedItems.sorted { $0.kind.rawValue < $1.kind.rawValue }
        }

        let tokens = q.components(separatedBy: CharacterSet.whitespaces).filter { !$0.isEmpty }

        let matched = indexedItems.filter { item in
            let label = item.label.lowercased()
            return tokens.allSatisfy { token in
                let clean = token.replacingOccurrences(of: "^[#@]+", with: "", options: NSString.CompareOptions.regularExpression)
                return label.contains(token) || label.contains(clean) || fnmatch(token, label, 0) == 0
            }
        }

        return matched.sorted {
            let l0 = $0.label.lowercased()
            let l1 = $1.label.lowercased()

            if l0 == q { return true }
            if l1 == q { return false }
            if $0.kind.rawValue != $1.kind.rawValue {
                return $0.kind.rawValue < $1.kind.rawValue
            }
            return l0 < l1
        }
    }
}

func buildSourceDumpText(paths: [String], root: URL) -> (text: String, tokens: Int, imageURLs: [URL]) {
    let sortedPaths = paths.sorted()
    var imageURLs: [URL] = []
    var nonImagePaths: [String] = []

    for rel in sortedPaths {
        let fileURL = root.appendingPathComponent(rel)
        if isImageFile(fileURL) {
            imageURLs.append(fileURL)
        } else {
            nonImagePaths.append(rel)
        }
    }

    if nonImagePaths.isEmpty && !imageURLs.isEmpty {
        return ("", 0, imageURLs)
    }

    var output: [String] = ["# SOURCE DUMP"]
    output.append("Source:    dump-src")
    output.append("Files:     \(sortedPaths.count)")
    if !imageURLs.isEmpty {
        output.append("Photos:    \(imageURLs.count) (attached to clipboard)")
    }
    output.append("")

    var totalChars = 0

    for rel in nonImagePaths {
        let fileURL = root.appendingPathComponent(rel)
        if isPDFFile(fileURL) {
            let pdfRes = extractPDFText(from: fileURL)
            let ocrNote = pdfRes.usedOCR ? " · OCR" : ""
            output.append("======================================================================")
            output.append("FILE: \(rel) (PDF · \(pdfRes.pageCount) pages\(ocrNote))")
            output.append("======================================================================\n")
            output.append(pdfRes.text + "\n")
            totalChars += pdfRes.text.count
            continue
        }

        output.append("======================================================================")
        output.append("FILE: \(rel)")
        output.append("======================================================================\n")

        guard let data = try? Data(contentsOf: fileURL) else {
            output.append("[READ ERROR]\n")
            continue
        }
        if isBinary(data: data) {
            output.append("[SKIPPED: binary]\n")
            continue
        }
        let content = String(data: data, encoding: .utf8) ?? ""
        output.append(content + "\n")
        totalChars += content.count
    }

    if !imageURLs.isEmpty {
        output.append("======================================================================")
        output.append("ATTACHED PHOTOS (\(imageURLs.count))")
        output.append("======================================================================")
        for imgURL in imageURLs {
            let relImg = imgURL.path.replacingOccurrences(of: root.standardizedFileURL.path + "/", with: "")
            let meta = imageMetadataAndPNGData(for: imgURL)
            let dimNote = meta.dimensions.isEmpty ? "" : " (\(meta.dimensions))"
            output.append("- \(relImg)\(dimNote)")
        }
        output.append("")
    }

    let totalTokens = totalChars > 0 ? max(1, totalChars / 4) : 0
    return (output.joined(separator: "\n"), totalTokens, imageURLs)
}

@discardableResult
func buildAndCopyPayload(paths: [String], root: URL) -> Int {
    let dump = buildSourceDumpText(paths: paths, root: root)
    let writePB = {
        writeDumpToPasteboard(
            text: dump.text.isEmpty ? nil : dump.text,
            imageURLs: dump.imageURLs
        )
    }
    if Thread.isMainThread { writePB() } else { DispatchQueue.main.sync { writePB() } }

    if dump.imageURLs.isEmpty {
        print("✅ Copied \(paths.count) file(s) to clipboard (~\(formatTokenCount(dump.tokens)) tokens).")
    } else if dump.text.isEmpty {
        print("✅ Copied \(dump.imageURLs.count) photo(s) to clipboard.")
    } else {
        print("✅ Copied \(paths.count) item(s) (\(dump.imageURLs.count) photo(s), ~\(formatTokenCount(dump.tokens)) tokens) to clipboard.")
    }
    return dump.tokens
}
