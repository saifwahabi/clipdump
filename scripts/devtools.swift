// ./scripts/devtools.swift
// Phase A: API Studio (HTTP Client, WebSocket Tester, macOS Keychain Secret Vault, History)
// Zero-idle native Swift/AppKit + URLSession + Security.framework.
// Compile together with clipdump.swift and life.swift.

import Foundation
import AppKit
import Security

let devToolsReadKinds: Set<String> = [
    "api", "api-secrets", "ws"
]

extension Notification.Name {
    static let clipDumpAPIHistoryDidChange = Notification.Name("ClipDumpAPIHistoryDidChange")
    static let clipDumpAPISecretsDidChange = Notification.Name("ClipDumpAPISecretsDidChange")
}

// MARK: - 1. macOS Keychain Secret Vault (AI never sees raw values)

enum APISecretVault {
    static let service = "com.local.clip-dump.api-secrets"

    static func sanitizeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")
        return String(trimmed.unicodeScalars.filter { allowed.contains($0) })
    }

    static func listNames() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let rows = item as? [[String: Any]] else {
            return []
        }
        let names = rows.compactMap { $0[kSecAttrAccount as String] as? String }
        return Array(Set(names)).sorted { $0.lowercased() < $1.lowercased() }
    }

    static func get(_ rawName: String) -> String? {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(name rawName: String, value: String) throws {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else {
            throw NSError(domain: "APISecretVault", code: 1, userInfo: [NSLocalizedDescriptionKey: "Secret name must use letters, numbers, _, ., or -"])
        }
        guard !value.isEmpty else {
            throw NSError(domain: "APISecretVault", code: 2, userInfo: [NSLocalizedDescriptionKey: "Secret value cannot be empty"])
        }
        let data = Data(value.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]
        let attrs: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
            }
            return
        }
        var addQuery = matchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NSError(domain: "APISecretVault", code: Int(addStatus), userInfo: [NSLocalizedDescriptionKey: "Keychain error (\(addStatus))"])
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
        }
    }

    @discardableResult
    static func delete(name rawName: String) -> Bool {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
            }
            return true
        }
        return false
    }

    static func substituteSecrets(in input: String) -> (resolved: String, used: [(name: String, value: String)], missing: [String]) {
        guard let rx = try? NSRegularExpression(pattern: #"\{\{secret:([A-Za-z0-9_.\-]+)\}\}"#) else {
            return (input, [], [])
        }
        let ns = input as NSString
        let matches = rx.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (input, [], []) }

        var out = input
        var used: [(String, String)] = []
        var missing: [String] = []
        var seenMissing = Set<String>()
        var seenUsed = Set<String>()

        for m in matches.reversed() {
            let key = ns.substring(with: m.range(at: 1))
            guard let fullRange = Range(m.range, in: out) else { continue }
            if let val = get(key) {
                out.replaceSubrange(fullRange, with: val)
                if !seenUsed.contains(key) {
                    seenUsed.insert(key)
                    used.append((key, val))
                }
            } else if !seenMissing.contains(key) {
                seenMissing.insert(key)
                missing.append(key)
            }
        }
        return (out, used, missing)
    }

    static func scrubSecrets(_ text: String, extraUsed: [(name: String, value: String)] = []) -> String {
        guard !text.isEmpty else { return text }
        var pairs = extraUsed
        var seen = Set(pairs.map { $0.name })
        for name in listNames() where !seen.contains(name) {
            if let val = get(name), val.count >= 4 {
                pairs.append((name, val))
                seen.insert(name)
            }
        }
        // Replace longest secrets first to avoid partial prefix masking
        pairs.sort { $0.value.count > $1.value.count }
        var result = text
        for (name, val) in pairs where val.count >= 4 {
            if result.contains(val) {
                result = result.replacingOccurrences(of: val, with: "[REDACTED:\(name)]")
            }
        }
        return result
    }
}

// MARK: - 2. API Models & History Store

struct APIRequestSpec {
    var method: String = "GET"
    var url: String = ""
    var headers: [(key: String, value: String)] = []
    var query: [(key: String, value: String)] = []
    var body: String = ""
    var timeoutSeconds: TimeInterval = 20
}

struct APIResponseResult {
    let ok: Bool
    let statusCode: Int
    let statusText: String
    let latencyMs: Int
    let headers: [(key: String, value: String)]
    let rawBody: String
    let formattedBody: String
    let sizeBytes: Int
    let error: String
}

struct APIHistoryRecord: Codable, Equatable {
    let id: String
    let timestamp: Date
    let method: String
    let url: String
    let headersText: String
    let queryText: String
    let bodyText: String
    let statusCode: Int
    let latencyMs: Int
}

final class APIHistoryStore {
    static let shared = APIHistoryStore()
    private let fileURL: URL
    private let lock = NSLock()
    private(set) var records: [APIHistoryRecord] = []

    private init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("api-history.json")
        load()
    }

    private func load() {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            records = []
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        records = (try? dec.decode([APIHistoryRecord].self, from: data)) ?? []
    }

    private func saveLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func append(_ rec: APIHistoryRecord) {
        lock.lock()
        records.insert(rec, at: 0)
        if records.count > 50 {
            records = Array(records.prefix(50))
        }
        saveLocked()
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .clipDumpAPIHistoryDidChange, object: nil)
        }
    }

    func clear() {
        lock.lock()
        records = []
        saveLocked()
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .clipDumpAPIHistoryDidChange, object: nil)
        }
    }
}

// MARK: - 3. HTTP & WebSocket Execution Engine

enum APIClientEngine {
    static let supportedMethods: [String] = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    static let maxResponseBytes = 32 * 1024

    static func parseKeyValueLines(_ text: String, separator: Character) -> [(key: String, value: String)] {
        var result: [(String, String)] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let idx = line.firstIndex(of: separator) else { continue }
            let k = line[..<idx].trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { result.append((String(k), String(v))) }
        }
        return result
    }

    static func serializeKeyValuePairs(_ pairs: [(key: String, value: String)], separator: String) -> String {
        pairs.map { "\($0.key)\(separator)\($0.value)" }.joined(separator: "\n")
    }

    static func parseAPIFrame(spec rawSpec: String, body rawBody: String) -> APIRequestSpec {
        var req = APIRequestSpec()
        let tokens = rawSpec.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)

        if tokens.count >= 2 {
            let first = tokens[0].uppercased()
            let second = tokens[1].uppercased()
            if supportedMethods.contains(first) {
                req.method = first
                req.url = tokens[1]
            } else if supportedMethods.contains(second) {
                req.url = tokens[0]
                req.method = second
            } else {
                req.url = tokens[0]
            }
        } else if let only = tokens.first {
            req.url = only
        }

        let lines = rawBody.components(separatedBy: .newlines)
        var bodyLines: [String] = []
        var inBody = false

        for line in lines {
            if inBody {
                bodyLines.append(line)
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !req.headers.isEmpty || !req.query.isEmpty {
                    inBody = true
                }
                continue
            }
            let lower = trimmed.lowercased()
            if lower == "body:" {
                inBody = true
                continue
            }
            if lower.hasPrefix("body:") {
                let rest = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { bodyLines.append(rest) }
                inBody = true
                continue
            }
            if lower.hasPrefix("header ") {
                let kv = String(trimmed.dropFirst(7))
                if let idx = kv.firstIndex(of: ":") {
                    req.headers.append((
                        String(kv[..<idx]).trimmingCharacters(in: .whitespaces),
                        String(kv[kv.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    ))
                }
                continue
            }
            if lower.hasPrefix("query ") || lower.hasPrefix("param ") {
                let kv = String(trimmed.dropFirst(6))
                if let idx = kv.firstIndex(of: "=") {
                    req.query.append((
                        String(kv[..<idx]).trimmingCharacters(in: .whitespaces),
                        String(kv[kv.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    ))
                }
                continue
            }
            if lower.hasPrefix("timeout:") {
                let num = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                if let sec = Double(num), sec > 0 {
                    req.timeoutSeconds = min(60, max(1, sec))
                }
                continue
            }
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.hasPrefix("```") {
                inBody = true
                bodyLines.append(line)
                continue
            }
            if let idx = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
                let v = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                if !k.contains(" ") && !k.isEmpty {
                    req.headers.append((k, v))
                    continue
                }
            }
            inBody = true
            bodyLines.append(line)
        }

        // Strip outer markdown fence if AI wrapped JSON body
        var bodyText = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if bodyText.hasPrefix("```") && bodyText.hasSuffix("```") {
            var fenceLines = bodyText.components(separatedBy: .newlines)
            if fenceLines.count >= 2 {
                fenceLines.removeFirst()
                fenceLines.removeLast()
                bodyText = fenceLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        req.body = bodyText
        return req
    }

    static func formatRequestAsFrame(_ req: APIRequestSpec) -> String {
        var lines: [String] = ["## @@api: \(req.method.uppercased()) \(req.url)"]
        for h in req.headers { lines.append("header \(h.key): \(h.value)") }
        for q in req.query { lines.append("query \(q.key)=\(q.value)") }
        if !req.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("body:")
            lines.append(req.body)
        }
        return lines.joined(separator: "\n")
    }

    static func buildURL(rawURL: String, query: [(key: String, value: String)]) -> URL? {
        guard var comps = URLComponents(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              comps.host != nil else {
            return nil
        }
        if !query.isEmpty {
            var items = comps.queryItems ?? []
            for q in query {
                items.append(URLQueryItem(name: q.key, value: q.value))
            }
            comps.queryItems = items
        }
        return comps.url
    }

    static func executeSync(_ spec: APIRequestSpec, recordHistory: Bool = true) -> APIResponseResult {
        var allUsed: [(name: String, value: String)] = []
        var allMissing: [String] = []

        func resolve(_ s: String) -> String {
            let r = APISecretVault.substituteSecrets(in: s)
            allUsed.append(contentsOf: r.used)
            for m in r.missing where !allMissing.contains(m) { allMissing.append(m) }
            return r.resolved
        }

        let resolvedURLString = resolve(spec.url)
        let resolvedQuery = spec.query.map { (resolve($0.key), resolve($0.value)) }
        let resolvedHeaders = spec.headers.map { (resolve($0.key), resolve($0.value)) }
        let resolvedBody = resolve(spec.body)

        guard allMissing.isEmpty else {
            return APIResponseResult(
                ok: false, statusCode: 0, statusText: "Missing Secret",
                latencyMs: 0, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0,
                error: "missing secret(s) in Keychain Vault: \(allMissing.joined(separator: ", ")). Add them in API → Secrets."
            )
        }

        guard let finalURL = buildURL(rawURL: resolvedURLString, query: resolvedQuery) else {
            return APIResponseResult(
                ok: false, statusCode: 0, statusText: "Invalid URL",
                latencyMs: 0, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0,
                error: "invalid http/https URL: '\(spec.url)'"
            )
        }

        var urlReq = URLRequest(url: finalURL)
        urlReq.httpMethod = spec.method.uppercased()
        urlReq.timeoutInterval = spec.timeoutSeconds
        for (k, v) in resolvedHeaders {
            urlReq.setValue(v, forHTTPHeaderField: k)
        }
        if !resolvedBody.isEmpty && !["GET", "HEAD"].contains(urlReq.httpMethod ?? "GET") {
            urlReq.httpBody = Data(resolvedBody.utf8)
            if urlReq.value(forHTTPHeaderField: "Content-Type") == nil {
                let t = resolvedBody.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.hasPrefix("{") || t.hasPrefix("[") {
                    urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = spec.timeoutSeconds
        cfg.timeoutIntervalForResource = spec.timeoutSeconds
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        let sem = DispatchSemaphore(value: 0)
        let started = Date()
        var respData: Data?
        var respObj: URLResponse?
        var respErr: Error?

        let task = session.dataTask(with: urlReq) { data, response, err in
            respData = data
            respObj = response
            respErr = err
            sem.signal()
        }
        task.resume()
        let waitRes = sem.wait(timeout: .now() + spec.timeoutSeconds + 2.0)
        let elapsedMs = Int(Date().timeIntervalSince(started) * 1000.0)

        if waitRes == .timedOut {
            task.cancel()
            return APIResponseResult(
                ok: false, statusCode: 0, statusText: "Timeout",
                latencyMs: elapsedMs, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0,
                error: "request timed out after \(Int(spec.timeoutSeconds))s"
            )
        }
        if let err = respErr {
            let safeErr = APISecretVault.scrubSecrets(err.localizedDescription, extraUsed: allUsed)
            return APIResponseResult(
                ok: false, statusCode: 0, statusText: "Error",
                latencyMs: elapsedMs, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0,
                error: safeErr
            )
        }

        let http = respObj as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 0
        let statusText = HTTPURLResponse.localizedString(forStatusCode: statusCode).capitalized
        var headerPairs: [(String, String)] = []
        if let rawHeaders = http?.allHeaderFields {
            for (k, v) in rawHeaders {
                let ks = String(describing: k)
                let vs = APISecretVault.scrubSecrets(String(describing: v), extraUsed: allUsed)
                headerPairs.append((ks, vs))
            }
            headerPairs.sort { $0.0.lowercased() < $1.0.lowercased() }
        }

        let data = respData ?? Data()
        let rawText = APISecretVault.scrubSecrets(String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>", extraUsed: allUsed)
        let formatted = prettyFormatIfJSON(rawText)

        if recordHistory {
            APIHistoryStore.shared.append(APIHistoryRecord(
                id: UUID().uuidString,
                timestamp: Date(),
                method: spec.method.uppercased(),
                url: spec.url,
                headersText: serializeKeyValuePairs(spec.headers, separator: ": "),
                queryText: serializeKeyValuePairs(spec.query, separator: "="),
                bodyText: spec.body,
                statusCode: statusCode,
                latencyMs: elapsedMs
            ))
        }

        return APIResponseResult(
            ok: true,
            statusCode: statusCode,
            statusText: statusText,
            latencyMs: elapsedMs,
            headers: headerPairs,
            rawBody: rawText,
            formattedBody: formatted,
            sizeBytes: data.count,
            error: ""
        )
    }

    static func prettyFormatIfJSON(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
              let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: []),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return str
    }

    static func formatClipboardMarkdown(spec: APIRequestSpec, res: APIResponseResult) -> String {
        var body = res.formattedBody
        var truncated = false
        if body.utf8.count > maxResponseBytes {
            body = String(body.prefix(maxResponseBytes))
            truncated = true
        }
        let headerPreview = res.headers.prefix(16).map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        let isJSON = body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") ||
                     body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
        let lang = isJSON ? "json" : "text"
        var out = "# API RESPONSE: \(spec.method.uppercased()) \(spec.url) (\(res.statusCode) \(res.statusText) · \(res.latencyMs)ms · \(res.sizeBytes)B)"
        if !headerPreview.isEmpty {
            out += "\n\n## Headers\n```text\n\(headerPreview)\n```"
        }
        out += "\n\n## Body\n```\(lang)\n\(body)\n```"
        if truncated {
            out += "\n\n_(Truncated to \(maxResponseBytes / 1024) KB — use API tab to inspect full body)_"
        }
        return out
    }

    static func runOneShotWebSocket(urlRaw: String, bodyRaw: String) -> (ok: Bool, summary: String, payload: String, error: String) {
        var allUsed: [(name: String, value: String)] = []
        var allMissing: [String] = []
        func resolve(_ s: String) -> String {
            let r = APISecretVault.substituteSecrets(in: s)
            allUsed.append(contentsOf: r.used)
            for m in r.missing where !allMissing.contains(m) { allMissing.append(m) }
            return r.resolved
        }

        let lines = bodyRaw.components(separatedBy: .newlines)
        var headers: [(String, String)] = []
        var timeoutSec: TimeInterval = 5.0
        var expectCount = 1
        var msgLines: [String] = []
        var inMsg = false

        for line in lines {
            if inMsg { msgLines.append(line); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            let l = t.lowercased()
            if t.isEmpty { if !headers.isEmpty { inMsg = true }; continue }
            if l == "send:" || l == "message:" || l == "body:" { inMsg = true; continue }
            if l.hasPrefix("timeout:") {
                if let v = Double(t.dropFirst(8).trimmingCharacters(in: .whitespaces)) {
                    timeoutSec = min(15, max(1, v))
                }
                continue
            }
            if l.hasPrefix("expect:") {
                if let v = Int(t.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                    expectCount = min(10, max(0, v))
                }
                continue
            }
            if l.hasPrefix("header ") {
                let kv = String(t.dropFirst(7))
                if let idx = kv.firstIndex(of: ":") {
                    headers.append((
                        String(kv[..<idx]).trimmingCharacters(in: .whitespaces),
                        String(kv[kv.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                    ))
                }
                continue
            }
            inMsg = true
            msgLines.append(line)
        }

        let resolvedURLStr = resolve(urlRaw.trimmingCharacters(in: .whitespacesAndNewlines))
        let resolvedHeaders = headers.map { (resolve($0.0), resolve($0.1)) }
        let messageText = resolve(msgLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))

        guard allMissing.isEmpty else {
            return (false, "", "", "missing secret(s): \(allMissing.joined(separator: ", "))")
        }
        guard let url = URL(string: resolvedURLStr),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss",
              url.host != nil else {
            return (false, "", "", "invalid ws/wss URL: '\(urlRaw)'")
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = timeoutSec
        for (k, v) in resolvedHeaders { req.setValue(v, forHTTPHeaderField: k) }

        let session = URLSession(configuration: .ephemeral)
        let ws = session.webSocketTask(with: req)
        ws.resume()
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        var transcript: [String] = []
        let lock = NSLock()
        let sem = DispatchSemaphore(value: 0)
        var sendErr: String?

        if !messageText.isEmpty {
            let sSem = DispatchSemaphore(value: 0)
            ws.send(.string(messageText)) { err in
                if let err = err { sendErr = err.localizedDescription }
                sSem.signal()
            }
            _ = sSem.wait(timeout: .now() + timeoutSec)
            if let se = sendErr {
                return (false, "", "", "websocket send failed: \(APISecretVault.scrubSecrets(se, extraUsed: allUsed))")
            }
            transcript.append("→ SENT: \(APISecretVault.scrubSecrets(messageText, extraUsed: allUsed))")
        }

        var received = 0
        func receiveNext() {
            guard received < expectCount else { sem.signal(); return }
            ws.receive { result in
                lock.lock()
                switch result {
                case .success(let msg):
                    received += 1
                    switch msg {
                    case .string(let s):
                        transcript.append("← RECV: \(APISecretVault.scrubSecrets(s, extraUsed: allUsed))")
                    case .data(let d):
                        transcript.append("← RECV: <binary \(d.count) bytes>")
                    @unknown default:
                        transcript.append("← RECV: <frame>")
                    }
                    lock.unlock()
                    receiveNext()
                case .failure(let err):
                    transcript.append("● CLOSE/ERR: \(APISecretVault.scrubSecrets(err.localizedDescription, extraUsed: allUsed))")
                    lock.unlock()
                    sem.signal()
                }
            }
        }
        if expectCount > 0 {
            receiveNext()
            _ = sem.wait(timeout: .now() + timeoutSec)
        }

        var body = transcript.isEmpty ? "(no messages received within \(Int(timeoutSec))s)" : transcript.joined(separator: "\n")
        if body.utf8.count > maxResponseBytes {
            body = String(body.prefix(maxResponseBytes)) + "\n...(truncated)"
        }
        let payload = "# WEBSOCKET: \(urlRaw)\n\n```text\n\(body)\n```"
        return (true, "\(urlRaw) (\(received) msg)", payload, "")
    }
}

final class WebSocketLiveSession {
    var onEvent: ((String) -> Void)?
    var onStateChange: ((Bool) -> Void)?
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var usedSecrets: [(name: String, value: String)] = []
    private(set) var isConnected = false

    func connect(urlRaw: String, headersText: String) {
        disconnect()
        usedSecrets = []
        let urlRes = APISecretVault.substituteSecrets(in: urlRaw.trimmingCharacters(in: .whitespacesAndNewlines))
        usedSecrets.append(contentsOf: urlRes.used)
        let hdrPairs = APIClientEngine.parseKeyValueLines(headersText, separator: ":")
        var resolvedHeaders: [(String, String)] = []
        var missing = urlRes.missing
        for (k, v) in hdrPairs {
            let kr = APISecretVault.substituteSecrets(in: k)
            let vr = APISecretVault.substituteSecrets(in: v)
            usedSecrets.append(contentsOf: kr.used)
            usedSecrets.append(contentsOf: vr.used)
            missing.append(contentsOf: kr.missing)
            missing.append(contentsOf: vr.missing)
            resolvedHeaders.append((kr.resolved, vr.resolved))
        }
        guard missing.isEmpty else {
            emit("✖ Missing secret(s): \(Array(Set(missing)).joined(separator: ", "))")
            return
        }
        guard let url = URL(string: urlRes.resolved),
              let scheme = url.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss",
              url.host != nil else {
            emit("✖ Invalid ws:// or wss:// URL")
            return
        }

        var req = URLRequest(url: url)
        for (k, v) in resolvedHeaders { req.setValue(v, forHTTPHeaderField: k) }

        let s = URLSession(configuration: .ephemeral)
        let t = s.webSocketTask(with: req)
        session = s
        task = t
        isConnected = true
        onStateChange?(true)
        emit("● Connecting to \(urlRaw)…")
        t.resume()
        listenLoop(task: t)
    }

    func send(_ text: String) {
        guard let t = task, isConnected else {
            emit("✖ Not connected")
            return
        }
        let r = APISecretVault.substituteSecrets(in: text)
        usedSecrets.append(contentsOf: r.used)
        if !r.missing.isEmpty {
            emit("✖ Missing secret(s): \(r.missing.joined(separator: ", "))")
            return
        }
        let safeDisplay = APISecretVault.scrubSecrets(text, extraUsed: usedSecrets)
        t.send(.string(r.resolved)) { [weak self] err in
            guard let self = self else { return }
            if let err = err {
                self.emit("✖ Send error: \(APISecretVault.scrubSecrets(err.localizedDescription, extraUsed: self.usedSecrets))")
            } else {
                self.emit("→ SENT: \(safeDisplay)")
            }
        }
    }

    func disconnect() {
        let was = isConnected
        isConnected = false
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
        task = nil
        session = nil
        if was {
            emit("● Disconnected")
            onStateChange?(false)
        }
    }

    private func listenLoop(task current: URLSessionWebSocketTask) {
        current.receive { [weak self] result in
            guard let self = self, self.task === current else { return }
            switch result {
            case .success(let msg):
                switch msg {
                case .string(let s):
                    self.emit("← RECV: \(APISecretVault.scrubSecrets(s, extraUsed: self.usedSecrets))")
                case .data(let d):
                    self.emit("← RECV: <binary \(d.count) bytes>")
                @unknown default:
                    self.emit("← RECV: <frame>")
                }
                self.listenLoop(task: current)
            case .failure(let err):
                self.isConnected = false
                self.emit("● Closed: \(APISecretVault.scrubSecrets(err.localizedDescription, extraUsed: self.usedSecrets))")
                DispatchQueue.main.async { self.onStateChange?(false) }
            }
        }
    }

    private func emit(_ line: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let stamped = "[\(f.string(from: Date()))] \(line)"
        DispatchQueue.main.async { [weak self] in
            self?.onEvent?(stamped)
        }
    }
}

// MARK: - 4. API Studio Page Controller (HTTP · WebSocket · Secrets · History)

final class APIPageController: NSObject {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var modeSegmented: NSSegmentedControl!
    private var httpPane = NSView()
    private var wsPane = NSView()
    private var secretsPane = NSView()
    private var historyPane = NSView()

    // HTTP UI
    private var methodPopup: NSPopUpButton!
    private var urlField: NSTextField!
    private var sendBtn: ActionButton!
    private var reqTabSegmented: NSSegmentedControl!
    private var headersTextView: NSTextView!
    private var paramsTextView: NSTextView!
    private var bodyTextView: NSTextView!
    private var authTypePopup: NSPopUpButton!
    private var authValueField: NSTextField!
    private var reqContainerHeaders: NSView!
    private var reqContainerParams: NSView!
    private var reqContainerBody: NSView!
    private var reqContainerAuth: NSView!

    private var statusBadgeLabel: NSTextField!
    private var metaLabel: NSTextField!
    private var respTabSegmented: NSSegmentedControl!
    private var respBodyView: NSTextView!
    private var respHeadersView: NSTextView!
    private var respBodyScroll: NSScrollView!
    private var respHeadersScroll: NSScrollView!
    private var lastResponseBody: String = ""

    // WebSocket UI
    private var wsSession = WebSocketLiveSession()
    private var wsURLField: NSTextField!
    private var wsHeadersField: NSTextField!
    private var wsConnectBtn: ActionButton!
    private var wsStatusLabel: NSTextField!
    private var wsLogView: NSTextView!
    private var wsMsgField: NSTextField!

    // Secrets UI
    private var secretNameField: NSTextField!
    private var secretValueField: NSSecureTextField!
    private var secretsListStack: NSStackView!

    // History UI
    private var historyListStack: NSStackView!

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        buildUI()
        wireWebSocket()
        NotificationCenter.default.addObserver(self, selector: #selector(reloadSecrets), name: .clipDumpAPISecretsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadHistory), name: .clipDumpAPIHistoryDidChange, object: nil)
        reload()
    }

    deinit {
        wsSession.disconnect()
        NotificationCenter.default.removeObserver(self)
    }

    func reload() {
        reloadSecrets()
        reloadHistory()
    }

    private func makeMonospaceEditor(editable: Bool, initial: String = "") -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let tv = NSTextView()
        tv.isEditable = editable
        tv.isSelectable = true
        tv.isRichText = false
        tv.usesFindBar = true
        tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.string = initial
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        scroll.documentView = tv
        return (scroll, tv)
    }

    private func buildUI() {
        view.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        let titleCol = NSStackView()
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2
        let titleLbl = NSTextField(labelWithString: "API Studio")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "HTTP/REST, WebSockets & Keychain Secret Vault (`{{secret:NAME}}`).",
            "HTTP/REST, WebSockets et coffre de secrets Keychain (`{{secret:NAME}}`)."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 12.5)
        subLbl.textColor = .secondaryLabelColor
        titleCol.addArrangedSubview(titleLbl)
        titleCol.addArrangedSubview(subLbl)
        header.addArrangedSubview(titleCol)

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        header.addArrangedSubview(sp)

        modeSegmented = NSSegmentedControl(
            labels: ["HTTP", "WebSocket", "Secrets", "History"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onModeChanged)
        )
        modeSegmented.selectedSegment = 0
        header.addArrangedSubview(modeSegmented)

        view.addSubview(header)
        for p in [httpPane, wsPane, secretsPane, historyPane] {
            p.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(p)
            NSLayoutConstraint.activate([
                p.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
                p.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
                p.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
                p.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20)
            ])
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])

        buildHTTPPane()
        buildWSPane()
        buildSecretsPane()
        buildHistoryPane()
        onModeChanged()
    }

    @objc private func onModeChanged() {
        let idx = modeSegmented.selectedSegment
        httpPane.isHidden = (idx != 0)
        wsPane.isHidden = (idx != 1)
        secretsPane.isHidden = (idx != 2)
        historyPane.isHidden = (idx != 3)
        if idx == 2 { reloadSecrets() }
        if idx == 3 { reloadHistory() }
    }

    private func buildHTTPPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.alignment = .centerY

        methodPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for m in APIClientEngine.supportedMethods { methodPopup.addItem(withTitle: m) }
        methodPopup.widthAnchor.constraint(equalToConstant: 96).isActive = true

        urlField = NSTextField()
        urlField.placeholderString = "https://httpbin.org/get"
        urlField.setContentHuggingPriority(.init(1), for: .horizontal)
        urlField.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

        sendBtn = makeActionButton("Send", symbol: "paperplane.fill", accent: true) { [weak self] in
            self?.runHTTPFromUI()
        }
        let copyFrameBtn = makeActionButton("Copy @@api", symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            guard let self = self else { return }
            let md = APIClientEngine.formatRequestAsFrame(self.currentRequestSpec())
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(md, forType: .string)
        }
        bar.addArrangedSubview(methodPopup)
        bar.addArrangedSubview(urlField)
        bar.addArrangedSubview(sendBtn)
        bar.addArrangedSubview(copyFrameBtn)

        reqTabSegmented = NSSegmentedControl(
            labels: ["Headers", "Params", "Body", "Auth"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onReqTabChanged)
        )
        reqTabSegmented.controlSize = .small
        reqTabSegmented.selectedSegment = 0

        let reqHost = NSView()
        reqHost.translatesAutoresizingMaskIntoConstraints = false
        reqHost.heightAnchor.constraint(equalToConstant: 145).isActive = true

        let (hdrScroll, hdrTV) = makeMonospaceEditor(editable: true, initial: "Accept: application/json")
        headersTextView = hdrTV
        reqContainerHeaders = hdrScroll

        let (prmScroll, prmTV) = makeMonospaceEditor(editable: true, initial: "")
        paramsTextView = prmTV
        reqContainerParams = prmScroll

        let (bdyScroll, bdyTV) = makeMonospaceEditor(editable: true, initial: "")
        bodyTextView = bdyTV
        reqContainerBody = bdyScroll

        let authStack = NSStackView()
        authStack.translatesAutoresizingMaskIntoConstraints = false
        authStack.orientation = .vertical
        authStack.alignment = .leading
        authStack.spacing = 8
        authTypePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        authTypePopup.addItems(withTitles: ["None", "Bearer Token", "API Key (X-API-Key)", "Basic Auth"])
        authValueField = NSTextField()
        authValueField.placeholderString = "{{secret:TEST_JWT}}"
        authValueField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let authHint = NSTextField(labelWithString: L10n.t(
            "Tip: Reference a Keychain key with {{secret:NAME}} so it never appears in logs or AI context.",
            "Astuce : utilisez {{secret:NAME}} pour référencer une clé Keychain sans l'exposer."
        ))
        authHint.font = NSFont.systemFont(ofSize: 11.5)
        authHint.textColor = .secondaryLabelColor
        authStack.addArrangedSubview(authTypePopup)
        authStack.addArrangedSubview(authValueField)
        authValueField.widthAnchor.constraint(equalTo: authStack.widthAnchor).isActive = true
        authStack.addArrangedSubview(authHint)
        reqContainerAuth = authStack

        for c in [reqContainerHeaders!, reqContainerParams!, reqContainerBody!, reqContainerAuth!] {
            reqHost.addSubview(c)
            NSLayoutConstraint.activate([
                c.topAnchor.constraint(equalTo: reqHost.topAnchor),
                c.leadingAnchor.constraint(equalTo: reqHost.leadingAnchor),
                c.trailingAnchor.constraint(equalTo: reqHost.trailingAnchor),
                c.bottomAnchor.constraint(equalTo: reqHost.bottomAnchor)
            ])
        }
        onReqTabChanged()

        // Response bar
        let respBar = NSStackView()
        respBar.orientation = .horizontal
        respBar.alignment = .centerY
        respBar.spacing = 10

        statusBadgeLabel = NSTextField(labelWithString: "Ready")
        statusBadgeLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        statusBadgeLabel.textColor = .secondaryLabelColor
        metaLabel = NSTextField(labelWithString: "")
        metaLabel.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        metaLabel.textColor = .secondaryLabelColor

        respTabSegmented = NSSegmentedControl(
            labels: ["Body", "Headers"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onRespTabChanged)
        )
        respTabSegmented.controlSize = .small
        respTabSegmented.selectedSegment = 0

        let copyRespBtn = makeActionButton("Copy Response", symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            guard let self = self, !self.lastResponseBody.isEmpty else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.lastResponseBody, forType: .string)
        }
        let rSp = NSView(); rSp.setContentHuggingPriority(.init(1), for: .horizontal)
        respBar.addArrangedSubview(statusBadgeLabel)
        respBar.addArrangedSubview(metaLabel)
        respBar.addArrangedSubview(rSp)
        respBar.addArrangedSubview(respTabSegmented)
        respBar.addArrangedSubview(copyRespBtn)

        let respHost = NSView()
        respHost.translatesAutoresizingMaskIntoConstraints = false
        let (rBodyScroll, rBodyTV) = makeMonospaceEditor(editable: false, initial: "")
        let (rHdrScroll, rHdrTV) = makeMonospaceEditor(editable: false, initial: "")
        respBodyScroll = rBodyScroll
        respBodyView = rBodyTV
        respHeadersScroll = rHdrScroll
        respHeadersView = rHdrTV
        for s in [respBodyScroll!, respHeadersScroll!] {
            respHost.addSubview(s)
            NSLayoutConstraint.activate([
                s.topAnchor.constraint(equalTo: respHost.topAnchor),
                s.leadingAnchor.constraint(equalTo: respHost.leadingAnchor),
                s.trailingAnchor.constraint(equalTo: respHost.trailingAnchor),
                s.bottomAnchor.constraint(equalTo: respHost.bottomAnchor)
            ])
        }
        onRespTabChanged()

        root.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(reqTabSegmented)
        root.addArrangedSubview(reqHost)
        reqHost.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(respBar)
        respBar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(respHost)
        respHost.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        httpPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: httpPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: httpPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: httpPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: httpPane.bottomAnchor)
        ])
    }

    @objc private func onReqTabChanged() {
        let i = reqTabSegmented.selectedSegment
        reqContainerHeaders.isHidden = (i != 0)
        reqContainerParams.isHidden = (i != 1)
        reqContainerBody.isHidden = (i != 2)
        reqContainerAuth.isHidden = (i != 3)
    }

    @objc private func onRespTabChanged() {
        let i = respTabSegmented.selectedSegment
        respBodyScroll.isHidden = (i != 0)
        respHeadersScroll.isHidden = (i != 1)
    }

    private func currentRequestSpec() -> APIRequestSpec {
        var req = APIRequestSpec()
        req.method = methodPopup.titleOfSelectedItem ?? "GET"
        req.url = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        req.headers = APIClientEngine.parseKeyValueLines(headersTextView.string, separator: ":")
        req.query = APIClientEngine.parseKeyValueLines(paramsTextView.string, separator: "=")
        req.body = bodyTextView.string
        let authVal = authValueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !authVal.isEmpty {
            switch authTypePopup.indexOfSelectedItem {
            case 1: req.headers.append(("Authorization", "Bearer \(authVal)"))
            case 2: req.headers.append(("X-API-Key", authVal))
            case 3: req.headers.append(("Authorization", "Basic \(authVal)"))
            default: break
            }
        }
        return req
    }

    private func runHTTPFromUI() {
        let req = currentRequestSpec()
        guard !req.url.isEmpty else {
            statusBadgeLabel.stringValue = "Enter a URL"
            statusBadgeLabel.textColor = .systemOrange
            return
        }
        statusBadgeLabel.stringValue = "Sending…"
        statusBadgeLabel.textColor = .systemTeal
        metaLabel.stringValue = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = APIClientEngine.executeSync(req)
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !res.error.isEmpty && res.statusCode == 0 {
                    self.statusBadgeLabel.stringValue = "Error"
                    self.statusBadgeLabel.textColor = .systemRed
                    self.respBodyView.string = res.error
                    self.lastResponseBody = res.error
                    self.respHeadersView.string = ""
                    return
                }
                self.statusBadgeLabel.stringValue = "\(res.statusCode) \(res.statusText)"
                if (200..<300).contains(res.statusCode) { self.statusBadgeLabel.textColor = .systemGreen }
                else if (300..<400).contains(res.statusCode) { self.statusBadgeLabel.textColor = .systemBlue }
                else if (400..<500).contains(res.statusCode) { self.statusBadgeLabel.textColor = .systemOrange }
                else { self.statusBadgeLabel.textColor = .systemRed }
                self.metaLabel.stringValue = "\(res.latencyMs) ms · \(res.sizeBytes) B"
                self.respBodyView.string = res.formattedBody
                self.lastResponseBody = res.formattedBody
                self.respHeadersView.string = res.headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
            }
        }
    }

    private func buildWSPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10

        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.alignment = .centerY

        wsURLField = NSTextField()
        wsURLField.placeholderString = "wss://echo.websocket.events"
        wsURLField.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        wsURLField.setContentHuggingPriority(.init(1), for: .horizontal)

        wsConnectBtn = makeActionButton("Connect", symbol: "bolt.horizontal.fill", accent: true) { [weak self] in
            guard let self = self else { return }
            if self.wsSession.isConnected {
                self.wsSession.disconnect()
            } else {
                self.wsSession.connect(urlRaw: self.wsURLField.stringValue, headersText: self.wsHeadersField.stringValue)
            }
        }
        wsStatusLabel = NSTextField(labelWithString: "Disconnected")
        wsStatusLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        wsStatusLabel.textColor = .secondaryLabelColor
        bar.addArrangedSubview(wsURLField)
        bar.addArrangedSubview(wsConnectBtn)
        bar.addArrangedSubview(wsStatusLabel)

        wsHeadersField = NSTextField()
        wsHeadersField.placeholderString = "Optional header e.g. Authorization: Bearer {{secret:TEST_JWT}}"
        wsHeadersField.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)

        let (logScroll, logTV) = makeMonospaceEditor(editable: false, initial: "")
        wsLogView = logTV

        let sendRow = NSStackView()
        sendRow.orientation = .horizontal
        sendRow.spacing = 8
        wsMsgField = NSTextField()
        wsMsgField.placeholderString = "{\"ping\": true}"
        wsMsgField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        wsMsgField.setContentHuggingPriority(.init(1), for: .horizontal)

        let sendMsgBtn = makeActionButton("Send", symbol: "arrow.up.circle.fill", accent: true) { [weak self] in
            guard let self = self else { return }
            let txt = self.wsMsgField.stringValue
            guard !txt.isEmpty else { return }
            self.wsSession.send(txt)
            self.wsMsgField.stringValue = ""
        }
        let copyLogBtn = makeActionButton("Copy Log", symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            guard let self = self else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.wsLogView.string, forType: .string)
        }
        let clearLogBtn = makeActionButton("Clear", symbol: "trash", controlSize: .small) { [weak self] in
            self?.wsLogView.string = ""
        }
        sendRow.addArrangedSubview(wsMsgField)
        sendRow.addArrangedSubview(sendMsgBtn)
        sendRow.addArrangedSubview(copyLogBtn)
        sendRow.addArrangedSubview(clearLogBtn)

        root.addArrangedSubview(bar)
        bar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(wsHeadersField)
        wsHeadersField.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(logScroll)
        logScroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(sendRow)
        sendRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        wsPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: wsPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: wsPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: wsPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: wsPane.bottomAnchor)
        ])
    }

    private func wireWebSocket() {
        wsSession.onEvent = { [weak self] line in
            guard let self = self else { return }
            let next = self.wsLogView.string.isEmpty ? line : (self.wsLogView.string + "\n" + line)
            self.wsLogView.string = next
            self.wsLogView.scrollToEndOfDocument(nil)
        }
        wsSession.onStateChange = { [weak self] connected in
            guard let self = self else { return }
            self.wsConnectBtn.title = connected ? "Disconnect" : "Connect"
            self.wsStatusLabel.stringValue = connected ? "Connected" : "Disconnected"
            self.wsStatusLabel.textColor = connected ? .systemGreen : .secondaryLabelColor
        }
    }

    private func buildSecretsPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12

        let formStack = NSStackView()
        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = 8
        formStack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)

        let info = NSTextField(labelWithString: L10n.t(
            "Stored securely in macOS Keychain. AI commands can reference {{secret:NAME}} and run `@@api-secrets` (names only) — raw values are never shown or echoed back.",
            "Stockés dans le Trousseau macOS. L'IA utilise {{secret:NAME}} et `@@api-secrets` (noms uniquement) sans jamais voir les valeurs."
        ))
        info.font = NSFont.systemFont(ofSize: 12)
        info.textColor = .secondaryLabelColor
        info.lineBreakMode = .byWordWrapping

        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        secretNameField = NSTextField()
        secretNameField.placeholderString = "TEST_JWT"
        secretNameField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        secretNameField.widthAnchor.constraint(equalToConstant: 180).isActive = true

        secretValueField = NSSecureTextField()
        secretValueField.placeholderString = "Paste secret / token value…"
        secretValueField.setContentHuggingPriority(.init(1), for: .horizontal)

        let saveBtn = makeActionButton("Save to Keychain", symbol: "key.fill", accent: true) { [weak self] in
            guard let self = self else { return }
            let name = APISecretVault.sanitizeName(self.secretNameField.stringValue)
            let val = self.secretValueField.stringValue
            guard !name.isEmpty, !val.isEmpty else { return }
            do {
                try APISecretVault.set(name: name, value: val)
                self.secretNameField.stringValue = ""
                self.secretValueField.stringValue = ""
                self.reloadSecrets()
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Could not save secret"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        row.addArrangedSubview(secretNameField)
        row.addArrangedSubview(secretValueField)
        row.addArrangedSubview(saveBtn)
        formStack.addArrangedSubview(info)
        info.widthAnchor.constraint(equalTo: formStack.widthAnchor, constant: -28).isActive = true
        formStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: formStack.widthAnchor, constant: -28).isActive = true

        let card = makeGlassCardBox(highlighted: false, innerStack: formStack)
        root.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        secretsListStack = NSStackView()
        secretsListStack.translatesAutoresizingMaskIntoConstraints = false
        secretsListStack.orientation = .vertical
        secretsListStack.alignment = .leading
        secretsListStack.spacing = 6
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = secretsListStack
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        secretsListStack.widthAnchor.constraint(equalTo: scroll.widthAnchor).isActive = true

        secretsPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: secretsPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: secretsPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: secretsPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: secretsPane.bottomAnchor)
        ])
    }

    @objc private func reloadSecrets() {
        guard let stack = secretsListStack else { return }
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        let names = APISecretVault.listNames()
        if names.isEmpty {
            let empty = NSTextField(labelWithString: "No API secrets stored yet.")
            empty.font = NSFont.systemFont(ofSize: 12.5)
            empty.textColor = .secondaryLabelColor
            stack.addArrangedSubview(empty)
            return
        }
        for name in names {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)

            let nameLbl = NSTextField(labelWithString: name)
            nameLbl.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
            let phLbl = NSTextField(labelWithString: "{{secret:\(name)}}")
            phLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            phLbl.textColor = .secondaryLabelColor
            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)

            let copyBtn = makeActionButton("Copy Placeholder", symbol: "doc.on.clipboard", controlSize: .small) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("{{secret:\(name)}}", forType: .string)
            }
            let rmBtn = makeActionButton("Delete", symbol: "trash", controlSize: .small) { [weak self] in
                APISecretVault.delete(name: name)
                self?.reloadSecrets()
            }
            row.addArrangedSubview(nameLbl)
            row.addArrangedSubview(phLbl)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(copyBtn)
            row.addArrangedSubview(rmBtn)
            let box = makeGlassCardBox(highlighted: false, innerStack: row)
            stack.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func buildHistoryPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10

        let topBar = NSStackView()
        topBar.orientation = .horizontal
        let lbl = NSTextField(labelWithString: "Recent Requests (secrets redacted)")
        lbl.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        lbl.textColor = .secondaryLabelColor
        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        let clr = makeActionButton("Clear History", symbol: "trash", controlSize: .small) { [weak self] in
            APIHistoryStore.shared.clear()
            self?.reloadHistory()
        }
        topBar.addArrangedSubview(lbl)
        topBar.addArrangedSubview(sp)
        topBar.addArrangedSubview(clr)
        root.addArrangedSubview(topBar)
        topBar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        historyListStack = NSStackView()
        historyListStack.translatesAutoresizingMaskIntoConstraints = false
        historyListStack.orientation = .vertical
        historyListStack.alignment = .leading
        historyListStack.spacing = 6
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = historyListStack
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        historyListStack.widthAnchor.constraint(equalTo: scroll.widthAnchor).isActive = true

        historyPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: historyPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: historyPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: historyPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: historyPane.bottomAnchor)
        ])
    }

    @objc private func reloadHistory() {
        guard let stack = historyListStack else { return }
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        let items = APIHistoryStore.shared.records
        if items.isEmpty {
            let empty = NSTextField(labelWithString: "No API requests yet.")
            empty.font = NSFont.systemFont(ofSize: 12.5)
            empty.textColor = .secondaryLabelColor
            stack.addArrangedSubview(empty)
            return
        }
        let df = DateFormatter(); df.dateFormat = "HH:mm:ss"
        for rec in items {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            row.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)

            let mLbl = NSTextField(labelWithString: rec.method)
            mLbl.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold)
            mLbl.widthAnchor.constraint(equalToConstant: 58).isActive = true

            let uLbl = NSTextField(labelWithString: rec.url)
            uLbl.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            uLbl.lineBreakMode = .byTruncatingMiddle
            uLbl.setContentCompressionResistancePriority(.init(1), for: .horizontal)

            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
            let sLbl = NSTextField(labelWithString: "\(rec.statusCode) · \(rec.latencyMs)ms · \(df.string(from: rec.timestamp))")
            sLbl.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            sLbl.textColor = .secondaryLabelColor

            let loadBtn = makeActionButton("Load", symbol: "arrow.uturn.left", controlSize: .small) { [weak self] in
                guard let self = self else { return }
                self.methodPopup.selectItem(withTitle: rec.method)
                self.urlField.stringValue = rec.url
                self.headersTextView.string = rec.headersText
                self.paramsTextView.string = rec.queryText
                self.bodyTextView.string = rec.bodyText
                self.modeSegmented.selectedSegment = 0
                self.onModeChanged()
            }
            row.addArrangedSubview(mLbl)
            row.addArrangedSubview(uLbl)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(sLbl)
            row.addArrangedSubview(loadBtn)

            let box = makeGlassCardBox(highlighted: false, innerStack: row)
            stack.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

// MARK: - 5. Router Action Dispatcher for DevTools

func handleDevToolsFrame(_ ctx: FrameContext, allowInteractivePrompt: Bool) -> FrameOutcome? {
    let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest

    switch ctx.kind {
    case "api-secrets":
        let names = APISecretVault.listNames()
        let body = names.isEmpty
            ? "(no secrets stored — add keys in Clip Dump → API Studio → Secrets)"
            : names.map { "- `\($0)` -> `{{secret:\($0)}}`" }.joined(separator: "\n")
        let payload = "# API SECRETS (\(names.count) key(s) — names only)\n\n\(body)"
        logActionOk(badge: "API", target: "\(names.count) secret name(s)", detail: "copied")
        return FrameOutcome(ok: true, badge: "API", target: "\(names.count) secret name(s)", detail: "copied", clipboardOutput: payload)

    case "api":
        let req = APIClientEngine.parseAPIFrame(spec: spec, body: ctx.body)
        guard !req.url.isEmpty else {
            let msg = "api requires `<METHOD> <URL>` or `<URL>`"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let isMutating = ["POST", "PUT", "PATCH", "DELETE"].contains(req.method.uppercased())
        let needsConfirm = isMutating || ctx.tag.lowercased() == "confirm"
        if ctx.dryRun {
            logActionOk(badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
        }
        if needsConfirm {
            let preview = APIClientEngine.formatRequestAsFrame(req)
            guard NativeLifeBridge.confirmWithScrollablePreview(
                title: L10n.t("Send \(req.method) API Request?", "Envoyer la requête API \(req.method) ?"),
                subtitle: req.url,
                body: preview,
                confirmLabel: L10n.t("Send Request", "Envoyer"),
                allowInteractive: allowInteractivePrompt
            ) else {
                let msg = "cancelled by user"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
            }
        }
        let res = APIClientEngine.executeSync(req)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        let payload = APIClientEngine.formatClipboardMarkdown(spec: req, res: res)
        let targetDesc = "\(req.method) \(req.url) -> \(res.statusCode)"
        logActionOk(badge: "API", target: targetDesc, detail: "\(res.latencyMs)ms")
        return FrameOutcome(ok: true, badge: "API", target: targetDesc, detail: "copied", clipboardOutput: payload)

    case "ws":
        if ctx.dryRun {
            logActionOk(badge: "WS", target: "dry-run \(spec)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "WS", target: "dry-run \(spec)", detail: "skipped")
        }
        if !ctx.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ctx.tag.lowercased() == "confirm" {
            guard NativeLifeBridge.confirmWithScrollablePreview(
                title: L10n.t("Open WebSocket Request?", "Ouvrir la connexion WebSocket ?"),
                subtitle: spec,
                body: "URL: \(spec)\n\n\(ctx.body)",
                confirmLabel: L10n.t("Connect & Send", "Connecter"),
                allowInteractive: allowInteractivePrompt
            ) else {
                let msg = "cancelled by user"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
            }
        }
        let res = APIClientEngine.runOneShotWebSocket(urlRaw: spec, bodyRaw: ctx.body)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        logActionOk(badge: "WS", target: res.summary, detail: "copied")
        return FrameOutcome(ok: true, badge: "WS", target: res.summary, detail: "copied", clipboardOutput: res.payload)

    default:
        return nil
    }
}
