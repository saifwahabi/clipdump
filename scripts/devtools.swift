// ./scripts/devtools.swift
// DevTools Suite: API/WebSocket Engine + Keychain Secret Vault + DB Studio (SQLite, PostgreSQL, MySQL, Redis)
// Zero-idle native Swift/AppKit + URLSession + Security.framework.
// Compile together with clipdump.swift and life.swift.

import Foundation
import AppKit
import Security

let devToolsReadKinds: Set<String> = [
    "api", "api-secrets", "ws",
    "db-list", "db-tables", "db-schema", "db-query"
]

extension Notification.Name {
    static let clipDumpAPIHistoryDidChange = Notification.Name("ClipDumpAPIHistoryDidChange")
    static let clipDumpAPISecretsDidChange = Notification.Name("ClipDumpAPISecretsDidChange")
    static let clipDumpDBConnectionsDidChange = Notification.Name("ClipDumpDBConnectionsDidChange")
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

    static func get(_ rawName: String, service svc: String = service) -> String? {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
            kSecAttrAccount as String: name,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(name rawName: String, value: String, service svc: String = service) throws {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else {
            throw NSError(domain: "APISecretVault", code: 1, userInfo: [NSLocalizedDescriptionKey: "Key name must use letters, numbers, _, ., or -"])
        }
        guard !value.isEmpty else {
            throw NSError(domain: "APISecretVault", code: 2, userInfo: [NSLocalizedDescriptionKey: "Secret value cannot be empty"])
        }
        let data = Data(value.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
            kSecAttrAccount as String: name
        ]
        let attrs: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            if svc == service {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
                }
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
        if svc == service {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
            }
        }
    }

    @discardableResult
    static func delete(name rawName: String, service svc: String = service) -> Bool {
        let name = sanitizeName(rawName)
        guard !name.isEmpty else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: svc,
            kSecAttrAccount as String: name
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess && svc == service {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .clipDumpAPISecretsDidChange, object: nil)
            }
        }
        return status == errSecSuccess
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

// MARK: - 2. HTTP & One-Shot WebSocket Engine (`@@api`, `@@api-secrets`, `@@ws`)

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

enum APIClientEngine {
    static let supportedMethods: [String] = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
    static let maxResponseBytes = 32 * 1024

    static func statusLabel(for code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 201: return "Created"
        case 202: return "Accepted"
        case 204: return "No Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 409: return "Conflict"
        case 422: return "Unprocessable Entity"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return HTTPURLResponse.localizedString(forStatusCode: code).capitalized
        }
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
            if inBody { bodyLines.append(line); continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !req.headers.isEmpty || !req.query.isEmpty { inBody = true }
                continue
            }
            let lower = trimmed.lowercased()
            if lower == "body:" { inBody = true; continue }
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
                if let sec = Double(String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespaces)), sec > 0 {
                    req.timeoutSeconds = min(60, max(1, sec))
                }
                continue
            }
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") || trimmed.hasPrefix("```") {
                inBody = true; bodyLines.append(line); continue
            }
            if let idx = trimmed.firstIndex(of: ":") {
                let k = String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
                let v = String(trimmed[trimmed.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                if !k.contains(" ") && !k.isEmpty {
                    req.headers.append((k, v)); continue
                }
            }
            inBody = true; bodyLines.append(line)
        }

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
            for q in query { items.append(URLQueryItem(name: q.key, value: q.value)) }
            comps.queryItems = items
        }
        return comps.url
    }

    static func executeSync(_ spec: APIRequestSpec) -> APIResponseResult {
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
                error: "missing secret(s) in Keychain Vault: \(allMissing.joined(separator: ", ")). Add them in Settings → API Secrets."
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
        for (k, v) in resolvedHeaders { urlReq.setValue(v, forHTTPHeaderField: k) }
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
            respData = data; respObj = response; respErr = err; sem.signal()
        }
        task.resume()
        let waitRes = sem.wait(timeout: .now() + spec.timeoutSeconds + 2.0)
        let elapsedMs = Int(Date().timeIntervalSince(started) * 1000.0)

        if waitRes == .timedOut {
            task.cancel()
            return APIResponseResult(ok: false, statusCode: 0, statusText: "Timeout", latencyMs: elapsedMs, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0, error: "request timed out after \(Int(spec.timeoutSeconds))s")
        }
        if let err = respErr {
            return APIResponseResult(ok: false, statusCode: 0, statusText: "Error", latencyMs: elapsedMs, headers: [], rawBody: "", formattedBody: "", sizeBytes: 0, error: APISecretVault.scrubSecrets(err.localizedDescription, extraUsed: allUsed))
        }

        let http = respObj as? HTTPURLResponse
        let statusCode = http?.statusCode ?? 0
        let statusText = statusLabel(for: statusCode)
        var headerPairs: [(String, String)] = []
        if let rawHeaders = http?.allHeaderFields {
            for (k, v) in rawHeaders {
                headerPairs.append((String(describing: k), APISecretVault.scrubSecrets(String(describing: v), extraUsed: allUsed)))
            }
            headerPairs.sort { $0.0.lowercased() < $1.0.lowercased() }
        }

        let data = respData ?? Data()
        let rawText = APISecretVault.scrubSecrets(String(data: data, encoding: .utf8) ?? "<binary \(data.count) bytes>", extraUsed: allUsed)
        let formatted = prettyFormatIfJSON(rawText)
        return APIResponseResult(ok: true, statusCode: statusCode, statusText: statusText, latencyMs: elapsedMs, headers: headerPairs, rawBody: rawText, formattedBody: formatted, sizeBytes: data.count, error: "")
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
        let t = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang = (t.hasPrefix("{") || t.hasPrefix("[")) ? "json" : "text"
        var out = "# API RESPONSE: \(spec.method.uppercased()) \(spec.url) (\(res.statusCode) \(res.statusText) · \(res.latencyMs)ms · \(res.sizeBytes)B)"
        if !headerPreview.isEmpty { out += "\n\n## Headers\n```text\n\(headerPreview)\n```" }
        out += "\n\n## Body\n```\(lang)\n\(body)\n```"
        if truncated { out += "\n\n_(Truncated to \(maxResponseBytes / 1024) KB)_" }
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
                if let v = Double(t.dropFirst(8).trimmingCharacters(in: .whitespaces)) { timeoutSec = min(15, max(1, v)) }
                continue
            }
            if l.hasPrefix("expect:") {
                if let v = Int(t.dropFirst(7).trimmingCharacters(in: .whitespaces)) { expectCount = min(10, max(0, v)) }
                continue
            }
            if l.hasPrefix("header ") {
                let kv = String(t.dropFirst(7))
                if let idx = kv.firstIndex(of: ":") {
                    headers.append((String(kv[..<idx]).trimmingCharacters(in: .whitespaces), String(kv[kv.index(after: idx)...]).trimmingCharacters(in: .whitespaces)))
                }
                continue
            }
            inMsg = true; msgLines.append(line)
        }

        let resolvedURLStr = resolve(urlRaw.trimmingCharacters(in: .whitespacesAndNewlines))
        let resolvedHeaders = headers.map { (resolve($0.0), resolve($0.1)) }
        let messageText = resolve(msgLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))

        guard allMissing.isEmpty else { return (false, "", "", "missing secret(s): \(allMissing.joined(separator: ", "))") }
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
        defer { ws.cancel(with: .normalClosure, reason: nil); session.invalidateAndCancel() }

        var transcript: [String] = []
        let lock = NSLock()
        let sem = DispatchSemaphore(value: 0)
        var sendErr: String?

        if !messageText.isEmpty {
            let sSem = DispatchSemaphore(value: 0)
            ws.send(.string(messageText)) { err in if let err = err { sendErr = err.localizedDescription }; sSem.signal() }
            _ = sSem.wait(timeout: .now() + timeoutSec)
            if let se = sendErr { return (false, "", "", "websocket send failed: \(APISecretVault.scrubSecrets(se, extraUsed: allUsed))") }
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
                    case .string(let s): transcript.append("← RECV: \(APISecretVault.scrubSecrets(s, extraUsed: allUsed))")
                    case .data(let d): transcript.append("← RECV: <binary \(d.count) bytes>")
                    @unknown default: transcript.append("← RECV: <frame>")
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
        if expectCount > 0 { receiveNext(); _ = sem.wait(timeout: .now() + timeoutSec) }

        var body = transcript.isEmpty ? "(no messages received within \(Int(timeoutSec))s)" : transcript.joined(separator: "\n")
        if body.utf8.count > maxResponseBytes { body = String(body.prefix(maxResponseBytes)) + "\n...(truncated)" }
        return (true, "\(urlRaw) (\(received) msg)", "# WEBSOCKET: \(urlRaw)\n\n```text\n\(body)\n```", "")
    }
}

// MARK: - 3. Database Studio Models & Keychain-Backed Connection Store

enum DBEngineKind: String, Codable, CaseIterable {
    case sqlite
    case postgres
    case mysql
    case redis

    var displayName: String {
        switch self {
        case .sqlite: return "SQLite"
        case .postgres: return "PostgreSQL"
        case .mysql: return "MySQL / MariaDB"
        case .redis: return "Redis"
        }
    }

    var defaultPort: Int {
        switch self {
        case .sqlite: return 0
        case .postgres: return 5432
        case .mysql: return 3306
        case .redis: return 6379
        }
    }

    var installHint: String {
        switch self {
        case .sqlite: return "Built into macOS (/usr/bin/sqlite3)"
        case .postgres: return "brew install libpq"
        case .mysql: return "brew install mysql-client"
        case .redis: return "brew install redis"
        }
    }
}

struct DBConnection: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var engine: DBEngineKind
    var host: String
    var port: Int
    var database: String
    var username: String
    var sqlitePath: String
    var readOnly: Bool
    var useURI: Bool

    var summaryLocation: String {
        if engine == .sqlite { return sqlitePath.isEmpty ? "(no file)" : sqlitePath }
        if useURI { return "(URI in Keychain)" }
        let p = port > 0 ? ":\(port)" : ""
        let db = database.isEmpty ? "" : "/\(database)"
        return "\(host.isEmpty ? "localhost" : host)\(p)\(db)"
    }
}

final class DBConnectionStore {
    static let shared = DBConnectionStore()
    static let keychainService = "com.local.clip-dump.db-secrets"

    private let fileURL: URL
    private let lock = NSLock()
    private(set) var connections: [DBConnection] = []

    private init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("db-connections.json")
        load()
    }

    private func load() {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            connections = []
            return
        }
        connections = (try? JSONDecoder().decode([DBConnection].self, from: data)) ?? []
    }

    private func saveLocked() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(connections) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func find(query: String) -> DBConnection? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let exact = connections.first(where: { $0.name.lowercased() == q || $0.id.lowercased() == q }) {
            return exact
        }
        return connections.first(where: { $0.name.lowercased().contains(q) })
    }

    func upsert(_ conn: DBConnection, secret: String?) throws {
        lock.lock()
        if let idx = connections.firstIndex(where: { $0.id == conn.id }) {
            connections[idx] = conn
        } else {
            connections.append(conn)
        }
        connections.sort { $0.name.lowercased() < $1.name.lowercased() }
        saveLocked()
        lock.unlock()

        if let sec = secret, !sec.isEmpty {
            try APISecretVault.set(name: conn.id, value: sec, service: Self.keychainService)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .clipDumpDBConnectionsDidChange, object: nil)
        }
    }

    func delete(id: String) {
        lock.lock()
        connections.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
        APISecretVault.delete(name: id, service: Self.keychainService)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .clipDumpDBConnectionsDidChange, object: nil)
        }
    }

    func secret(for conn: DBConnection) -> String? {
        return APISecretVault.get(conn.id, service: Self.keychainService)
    }
}

struct DBQueryResult {
    let ok: Bool
    let columns: [String]
    let rows: [[String]]
    let rawOutput: String
    let elapsedMs: Int
    let truncated: Bool
    let error: String

    func asMarkdownTable(title: String? = nil, maxBytes: Int = 32 * 1024) -> String {
        var lines: [String] = []
        if let t = title, !t.isEmpty { lines.append(t) }
        if !columns.isEmpty {
            func esc(_ s: String) -> String {
                s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
            }
            lines.append("| " + columns.map(esc).joined(separator: " | ") + " |")
            lines.append("| " + columns.map { _ in "---" }.joined(separator: " | ") + " |")
            for row in rows {
                let padded = (0..<columns.count).map { $0 < row.count ? esc(row[$0]) : "" }
                lines.append("| " + padded.joined(separator: " | ") + " |")
            }
            if truncated {
                lines.append("\n_(Truncated — showing first \(rows.count) row(s))_")
            }
        } else {
            let text = rawOutput.isEmpty ? "(no rows returned)" : rawOutput
            lines.append("```text\n\(text)\n```")
        }
        var out = lines.joined(separator: "\n")
        if out.utf8.count > maxBytes {
            out = String(out.prefix(maxBytes)) + "\n\n_(Truncated to \(maxBytes / 1024) KB)_"
        }
        return out
    }

    func asJSONString(maxBytes: Int = 32 * 1024) -> String {
        guard !columns.isEmpty else { return rawOutput }
        let objects: [[String: String]] = rows.map { row in
            var dict: [String: String] = [:]
            for (idx, col) in columns.enumerated() {
                dict[col] = idx < row.count ? row[idx] : ""
            }
            return dict
        }
        guard let data = try? JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys]),
              var str = String(data: data, encoding: .utf8) else {
            return rawOutput
        }
        if str.utf8.count > maxBytes {
            str = String(str.prefix(maxBytes)) + "\n...(truncated)"
        }
        return str
    }
}

// MARK: - 4. Database CLI Driver Engine

enum DatabaseEngine {
    static func driverPath(for engine: DBEngineKind) -> String? {
        let fm = FileManager.default
        let candidates: [String]
        switch engine {
        case .sqlite:
            candidates = ["/usr/bin/sqlite3", "/opt/homebrew/bin/sqlite3", "/usr/local/bin/sqlite3"]
        case .postgres:
            candidates = [
                "/opt/homebrew/bin/psql",
                "/opt/homebrew/opt/libpq/bin/psql",
                "/usr/local/bin/psql",
                "/usr/local/opt/libpq/bin/psql",
                "/Applications/Postgres.app/Contents/Versions/latest/bin/psql"
            ]
        case .mysql:
            candidates = [
                "/opt/homebrew/bin/mysql",
                "/opt/homebrew/opt/mysql-client/bin/mysql",
                "/usr/local/bin/mysql",
                "/usr/local/opt/mysql-client/bin/mysql"
            ]
        case .redis:
            candidates = ["/opt/homebrew/bin/redis-cli", "/usr/local/bin/redis-cli"]
        }
        for p in candidates where fm.isExecutableFile(atPath: p) {
            return p
        }
        // Fallback PATH lookup
        let toolName: String
        switch engine {
        case .sqlite: toolName = "sqlite3"
        case .postgres: toolName = "psql"
        case .mysql: toolName = "mysql"
        case .redis: toolName = "redis-cli"
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathEnv.split(separator: ":") {
            let full = String(dir) + "/" + toolName
            if fm.isExecutableFile(atPath: full) { return full }
        }
        return nil
    }

    static func isMutatingQuery(_ raw: String, engine: DBEngineKind) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        if engine == .redis {
            let first = s.split(whereSeparator: { $0.isWhitespace }).first.map { $0.uppercased() } ?? ""
            let readCmds: Set<String> = [
                "GET", "MGET", "EXISTS", "KEYS", "SCAN", "TYPE", "TTL", "PTTL",
                "HGET", "HGETALL", "HKEYS", "HVALS", "HLEN", "HMGET",
                "LRANGE", "LLEN", "LINDEX", "SMEMBERS", "SCARD", "SISMEMBER",
                "ZRANGE", "ZREVRANGE", "ZCARD", "ZSCORE", "INFO", "PING", "DBSIZE", "CONFIG"
            ]
            if first == "CONFIG" {
                let parts = s.split(whereSeparator: { $0.isWhitespace }).map { $0.uppercased() }
                return !(parts.count >= 2 && parts[1] == "GET")
            }
            return !readCmds.contains(first)
        }
        // Strip leading SQL comments
        let lines = s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("--") }
        let cleaned = lines.joined(separator: " ").uppercased()
        let writeWords = [
            "INSERT", "UPDATE", "DELETE", "DROP", "ALTER", "TRUNCATE", "CREATE",
            "REPLACE", "GRANT", "REVOKE", "VACUUM", "ATTACH", "DETACH", "COPY", "MERGE", "CALL", "DO"
        ]
        for w in writeWords {
            if let rx = try? NSRegularExpression(pattern: "\\b\(w)\\b"),
               rx.firstMatch(in: cleaned, range: NSRange(location: 0, length: (cleaned as NSString).length)) != nil {
                return true
            }
        }
        return false
    }

    private static func runCLI(executable: String, args: [String], extraEnv: [String: String], stdinData: Data? = nil, timeout: TimeInterval = 20) -> (ok: Bool, stdout: String, stderr: String, elapsedMs: Int) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extraEnv { env[k] = v }
        p.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        if let input = stdinData {
            let inPipe = Pipe()
            p.standardInput = inPipe
            try? p.run()
            inPipe.fileHandleForWriting.write(input)
            try? inPipe.fileHandleForWriting.close()
        } else {
            do { try p.run() } catch {
                return (false, "", error.localizedDescription, 0)
            }
        }

        let started = Date()
        var timedOut = false
        let killer = DispatchWorkItem {
            if p.isRunning {
                timedOut = true
                p.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        killer.cancel()

        let elapsed = Int(Date().timeIntervalSince(started) * 1000.0)
        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        if timedOut {
            return (false, stdout, "Query timed out after \(Int(timeout))s", elapsed)
        }
        return (p.terminationStatus == 0, stdout, stderr, elapsed)
    }

    private static func parseTSV(_ raw: String, maxRows: Int) -> (columns: [String], rows: [[String]], truncated: Bool) {
        let lines = raw.components(separatedBy: .newlines).filter { !$0.isEmpty }
        guard let first = lines.first else { return ([], [], false) }
        let cols = first.components(separatedBy: "\t")
        let dataLines = Array(lines.dropFirst())
        let truncated = dataLines.count > maxRows
        let slice = truncated ? Array(dataLines.prefix(maxRows)) : dataLines
        let rows = slice.map { $0.components(separatedBy: "\t") }
        return (cols, rows, truncated)
    }

    private static func parseSQLiteJSON(_ raw: String, maxRows: Int) -> (columns: [String], rows: [[String]], truncated: Bool)? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("["), let data = t.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return nil
        }
        guard let first = arr.first else { return ([], [], false) }
        let cols = first.keys.sorted()
        let truncated = arr.count > maxRows
        let slice = truncated ? Array(arr.prefix(maxRows)) : arr
        let rows: [[String]] = slice.map { obj in
            cols.map { key in
                guard let val = obj[key], !(val is NSNull) else { return "NULL" }
                return String(describing: val)
            }
        }
        return (cols, rows, truncated)
    }

    static func scrubSecret(_ text: String, secret: String?) -> String {
        guard let s = secret, s.count >= 4, text.contains(s) else { return text }
        return text.replacingOccurrences(of: s, with: "[REDACTED]")
    }

    static func executeQuery(conn: DBConnection, query: String, maxRows: Int = 100) -> DBQueryResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: 0, truncated: false, error: "Query is empty.")
        }
        guard let driver = driverPath(for: conn.engine) else {
            return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: 0, truncated: false, error: "\(conn.engine.displayName) CLI not installed. Install with: \(conn.engine.installHint)")
        }

        let secret = DBConnectionStore.shared.secret(for: conn)
        switch conn.engine {
        case .sqlite:
            guard FileManager.default.fileExists(atPath: conn.sqlitePath) else {
                return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: 0, truncated: false, error: "SQLite file not found: \(conn.sqlitePath)")
            }
            var args = [String]()
            if conn.readOnly { args.append("-readonly") }
            args.append(contentsOf: ["-json", conn.sqlitePath, trimmed])
            let res = runCLI(executable: driver, args: args, extraEnv: [:])
            guard res.ok else {
                return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: res.elapsedMs, truncated: false, error: res.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            if let parsed = parseSQLiteJSON(res.stdout, maxRows: maxRows) {
                return DBQueryResult(ok: true, columns: parsed.columns, rows: parsed.rows, rawOutput: res.stdout, elapsedMs: res.elapsedMs, truncated: parsed.truncated, error: "")
            }
            return DBQueryResult(ok: true, columns: [], rows: [], rawOutput: res.stdout.trimmingCharacters(in: .whitespacesAndNewlines), elapsedMs: res.elapsedMs, truncated: false, error: "")

        case .postgres:
            var args = ["-X", "-v", "ON_ERROR_STOP=1", "-A", "-F", "\t", "-P", "footer=off"]
            var env: [String: String] = [:]
            if conn.useURI {
                guard let uri = secret, !uri.isEmpty else {
                    return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: 0, truncated: false, error: "Missing PostgreSQL connection URI in Keychain.")
                }
                args.append(uri)
            } else {
                args.append(contentsOf: ["-h", conn.host.isEmpty ? "localhost" : conn.host])
                if conn.port > 0 { args.append(contentsOf: ["-p", String(conn.port)]) }
                if !conn.username.isEmpty { args.append(contentsOf: ["-U", conn.username]) }
                if !conn.database.isEmpty { args.append(contentsOf: ["-d", conn.database]) }
                if let pw = secret, !pw.isEmpty { env["PGPASSWORD"] = pw }
            }
            let effectiveSQL = conn.readOnly ? "SET default_transaction_read_only = on;\n\(trimmed)" : trimmed
            args.append(contentsOf: ["-c", effectiveSQL])
            let res = runCLI(executable: driver, args: args, extraEnv: env)
            guard res.ok else {
                return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: res.elapsedMs, truncated: false, error: scrubSecret(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret))
            }
            let outClean = scrubSecret(res.stdout, secret: secret)
            let parsed = parseTSV(outClean, maxRows: maxRows)
            return DBQueryResult(ok: true, columns: parsed.columns, rows: parsed.rows, rawOutput: outClean.trimmingCharacters(in: .whitespacesAndNewlines), elapsedMs: res.elapsedMs, truncated: parsed.truncated, error: "")

        case .mysql:
            var args = ["--batch"]
            var env: [String: String] = [:]
            if !conn.host.isEmpty { args.append(contentsOf: ["-h", conn.host]) }
            if conn.port > 0 { args.append(contentsOf: ["-P", String(conn.port)]) }
            if !conn.username.isEmpty { args.append(contentsOf: ["-u", conn.username]) }
            if !conn.database.isEmpty { args.append(conn.database) }
            if let pw = secret, !pw.isEmpty { env["MYSQL_PWD"] = pw }
            args.append(contentsOf: ["-e", trimmed])
            let res = runCLI(executable: driver, args: args, extraEnv: env)
            guard res.ok else {
                return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: res.elapsedMs, truncated: false, error: scrubSecret(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret))
            }
            let outClean = scrubSecret(res.stdout, secret: secret)
            let parsed = parseTSV(outClean, maxRows: maxRows)
            return DBQueryResult(ok: true, columns: parsed.columns, rows: parsed.rows, rawOutput: outClean.trimmingCharacters(in: .whitespacesAndNewlines), elapsedMs: res.elapsedMs, truncated: parsed.truncated, error: "")

        case .redis:
            var args: [String] = []
            var env: [String: String] = [:]
            if conn.useURI {
                guard let uri = secret, !uri.isEmpty else {
                    return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: 0, truncated: false, error: "Missing Redis URI in Keychain.")
                }
                args.append(contentsOf: ["-u", uri])
            } else {
                args.append(contentsOf: ["-h", conn.host.isEmpty ? "127.0.0.1" : conn.host])
                if conn.port > 0 { args.append(contentsOf: ["-p", String(conn.port)]) }
                if !conn.database.isEmpty { args.append(contentsOf: ["-n", conn.database]) }
                if let pw = secret, !pw.isEmpty { env["REDISCLI_AUTH"] = pw }
            }
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            args.append(contentsOf: tokens)
            let res = runCLI(executable: driver, args: args, extraEnv: env)
            guard res.ok else {
                return DBQueryResult(ok: false, columns: [], rows: [], rawOutput: "", elapsedMs: res.elapsedMs, truncated: false, error: scrubSecret(res.stderr.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret))
            }
            let outClean = scrubSecret(res.stdout.trimmingCharacters(in: .whitespacesAndNewlines), secret: secret)
            return DBQueryResult(ok: true, columns: [], rows: [], rawOutput: outClean, elapsedMs: res.elapsedMs, truncated: false, error: "")
        }
    }

    static func listTables(conn: DBConnection) -> DBQueryResult {
        switch conn.engine {
        case .sqlite:
            return executeQuery(conn: conn, query: "SELECT name, type FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%' ORDER BY type, name;")
        case .postgres:
            return executeQuery(conn: conn, query: "SELECT table_schema, table_name, table_type FROM information_schema.tables WHERE table_schema NOT IN ('pg_catalog','information_schema') ORDER BY table_schema, table_name;")
        case .mysql:
            return executeQuery(conn: conn, query: "SHOW FULL TABLES;")
        case .redis:
            return executeQuery(conn: conn, query: "SCAN 0 COUNT 100")
        }
    }

    static func describeSchema(conn: DBConnection, table: String?) -> DBQueryResult {
        let tbl = (table ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " `\"'"))
        switch conn.engine {
        case .sqlite:
            if tbl.isEmpty {
                return executeQuery(conn: conn, query: "SELECT name, type, sql FROM sqlite_master WHERE type IN ('table','view','index') AND name NOT LIKE 'sqlite_%' ORDER BY type, name;")
            }
            let safe = tbl.replacingOccurrences(of: "'", with: "''")
            return executeQuery(conn: conn, query: "PRAGMA table_info('\(safe)');")
        case .postgres:
            if tbl.isEmpty {
                return executeQuery(conn: conn, query: "SELECT table_schema, table_name, column_name, data_type, is_nullable FROM information_schema.columns WHERE table_schema NOT IN ('pg_catalog','information_schema') ORDER BY table_schema, table_name, ordinal_position;", maxRows: 200)
            }
            let safe = tbl.replacingOccurrences(of: "'", with: "''")
            return executeQuery(conn: conn, query: "SELECT column_name, data_type, is_nullable, column_default FROM information_schema.columns WHERE table_name = '\(safe)' ORDER BY ordinal_position;")
        case .mysql:
            if tbl.isEmpty {
                return executeQuery(conn: conn, query: "SELECT table_name, column_name, column_type, is_nullable, column_key FROM information_schema.columns WHERE table_schema = DATABASE() ORDER BY table_name, ordinal_position;", maxRows: 200)
            }
            let safe = tbl.replacingOccurrences(of: "`", with: "")
            return executeQuery(conn: conn, query: "SHOW FULL COLUMNS FROM `\(safe)`;")
        case .redis:
            return executeQuery(conn: conn, query: "INFO keyspace")
        }
    }
}

// MARK: - 5. DB Studio Page Controller (Query · Schema · Connections)

final class DBPageController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let view = NSView()
    weak var menuController: MenuBarController?

    private var modeSegmented: NSSegmentedControl!
    private var queryPane = NSView()
    private var schemaPane = NSView()
    private var connsPane = NSView()

    // Query UI
    private var queryConnPopup: NSPopUpButton!
    private var sqlTextView: NSTextView!
    private var queryStatusLabel: NSTextField!
    private var resultTable: NSTableView!
    private var resultTableScroll: NSScrollView!
    private var resultRawScroll: NSScrollView!
    private var resultRawView: NSTextView!
    private var lastResult: DBQueryResult?

    // Schema UI
    private var schemaConnPopup: NSPopUpButton!
    private var tablesListStack: NSStackView!
    private var schemaDetailView: NSTextView!
    private var selectedSchemaTable: String = ""

    // Connections UI
    private var connNameField: NSTextField!
    private var connEnginePopup: NSPopUpButton!
    private var connHostField: NSTextField!
    private var connPortField: NSTextField!
    private var connDBField: NSTextField!
    private var connUserField: NSTextField!
    private var connSecretField: NSSecureTextField!
    private var connSQLiteField: NSTextField!
    private var connReadOnlyCheck: NSButton!
    private var connURICheck: NSButton!
    private var connBrowseBtn: ActionButton!
    private var connsListStack: NSStackView!
    private var driverStatusLabel: NSTextField!
    private var editingConnId: String?

    init(menuController: MenuBarController?) {
        self.menuController = menuController
        super.init()
        buildUI()
        NotificationCenter.default.addObserver(self, selector: #selector(onConnectionsChanged), name: .clipDumpDBConnectionsDidChange, object: nil)
        reload()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func reload() {
        syncConnectionPopups()
        reloadConnectionsList()
        reloadSchemaTables()
    }

    @objc private func onConnectionsChanged() {
        reload()
    }

    private func makeMonospaceEditor(editable: Bool, initial: String = "") -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !editable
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
        let titleLbl = NSTextField(labelWithString: "Database Studio")
        titleLbl.font = NSFont.systemFont(ofSize: 22, weight: .bold)
        let subLbl = NSTextField(labelWithString: L10n.t(
            "SQLite, PostgreSQL, MySQL & Redis · Passwords stored in Keychain · `@@db-list`, `@@db-tables`, `@@db-schema`, `@@db-query`.",
            "SQLite, PostgreSQL, MySQL & Redis · Mots de passe dans Keychain · `@@db-list`, `@@db-tables`, `@@db-schema`, `@@db-query`."
        ))
        subLbl.font = NSFont.systemFont(ofSize: 12)
        subLbl.textColor = .secondaryLabelColor
        titleCol.addArrangedSubview(titleLbl)
        titleCol.addArrangedSubview(subLbl)
        header.addArrangedSubview(titleCol)

        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        header.addArrangedSubview(sp)

        modeSegmented = NSSegmentedControl(
            labels: ["Query", "Schema", "Connections"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(onModeChanged)
        )
        modeSegmented.selectedSegment = 0
        header.addArrangedSubview(modeSegmented)

        view.addSubview(header)
        for p in [queryPane, schemaPane, connsPane] {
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

        buildQueryPane()
        buildSchemaPane()
        buildConnectionsPane()
        onModeChanged()
    }

    @objc private func onModeChanged() {
        let i = modeSegmented.selectedSegment
        queryPane.isHidden = (i != 0)
        schemaPane.isHidden = (i != 1)
        connsPane.isHidden = (i != 2)
        if i == 1 { reloadSchemaTables() }
        if i == 2 { reloadConnectionsList() }
    }

    private func selectedConnection(from popup: NSPopUpButton?) -> DBConnection? {
        guard let id = popup?.selectedItem?.representedObject as? String else { return nil }
        return DBConnectionStore.shared.connections.first(where: { $0.id == id })
    }

    private func syncConnectionPopups() {
        let conns = DBConnectionStore.shared.connections
        for popup in [queryConnPopup, schemaConnPopup].compactMap({ $0 }) {
            let prevId = popup.selectedItem?.representedObject as? String
            popup.removeAllItems()
            if conns.isEmpty {
                popup.addItem(withTitle: "(No connections — add one in Connections)")
                popup.isEnabled = false
                continue
            }
            popup.isEnabled = true
            for c in conns {
                let item = NSMenuItem(title: "\(c.name) (\(c.engine.displayName))", action: nil, keyEquivalent: "")
                item.representedObject = c.id
                popup.menu?.addItem(item)
            }
            if let prev = prevId, let idx = conns.firstIndex(where: { $0.id == prev }) {
                popup.selectItem(at: idx)
            }
        }
    }

    private func buildQueryPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10

        let topBar = NSStackView()
        topBar.orientation = .horizontal
        topBar.alignment = .centerY
        topBar.spacing = 8

        queryConnPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        queryConnPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        let runBtn = makeActionButton("Run Query", symbol: "play.fill", accent: true) { [weak self] in
            self?.runQueryFromUI()
        }
        let copyMdBtn = makeActionButton("Copy Markdown", symbol: "doc.on.clipboard", controlSize: .small) { [weak self] in
            guard let res = self?.lastResult else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(res.asMarkdownTable(), forType: .string)
        }
        let copyJsonBtn = makeActionButton("Copy JSON", symbol: "curlybraces", controlSize: .small) { [weak self] in
            guard let res = self?.lastResult else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(res.asJSONString(), forType: .string)
        }
        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        topBar.addArrangedSubview(queryConnPopup)
        topBar.addArrangedSubview(runBtn)
        topBar.addArrangedSubview(sp)
        topBar.addArrangedSubview(copyMdBtn)
        topBar.addArrangedSubview(copyJsonBtn)

        let (sqlScroll, sqlTV) = makeMonospaceEditor(editable: true, initial: "SELECT 1 AS ok;")
        sqlTextView = sqlTV
        sqlScroll.heightAnchor.constraint(equalToConstant: 120).isActive = true

        queryStatusLabel = NSTextField(labelWithString: "Ready")
        queryStatusLabel.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        queryStatusLabel.textColor = .secondaryLabelColor

        let resultHost = NSView()
        resultHost.translatesAutoresizingMaskIntoConstraints = false

        resultTable = NSTableView()
        resultTable.usesAlternatingRowBackgroundColors = true
        resultTable.dataSource = self
        resultTable.delegate = self
        resultTable.columnAutoresizingStyle = .noColumnAutoresizing
        resultTableScroll = NSScrollView()
        resultTableScroll.translatesAutoresizingMaskIntoConstraints = false
        resultTableScroll.hasVerticalScroller = true
        resultTableScroll.hasHorizontalScroller = true
        resultTableScroll.borderType = .bezelBorder
        resultTableScroll.documentView = resultTable

        let (rawScroll, rawTV) = makeMonospaceEditor(editable: false, initial: "")
        resultRawScroll = rawScroll
        resultRawView = rawTV
        resultRawScroll.isHidden = true

        for v in [resultTableScroll!, resultRawScroll!] {
            resultHost.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: resultHost.topAnchor),
                v.leadingAnchor.constraint(equalTo: resultHost.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: resultHost.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: resultHost.bottomAnchor)
            ])
        }

        root.addArrangedSubview(topBar)
        topBar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(sqlScroll)
        sqlScroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(queryStatusLabel)
        root.addArrangedSubview(resultHost)
        resultHost.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        queryPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: queryPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: queryPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: queryPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: queryPane.bottomAnchor)
        ])
    }

    private func runQueryFromUI() {
        guard let conn = selectedConnection(from: queryConnPopup) else {
            queryStatusLabel.stringValue = "Add a connection first in the Connections tab."
            queryStatusLabel.textColor = .systemOrange
            return
        }
        let sql = sqlTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sql.isEmpty else { return }

        if conn.readOnly && DatabaseEngine.isMutatingQuery(sql, engine: conn.engine) {
            queryStatusLabel.stringValue = "Blocked: '\(conn.name)' is set to Read-Only."
            queryStatusLabel.textColor = .systemRed
            return
        }

        queryStatusLabel.stringValue = "Running on \(conn.name)…"
        queryStatusLabel.textColor = .systemTeal
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = DatabaseEngine.executeQuery(conn: conn, query: sql, maxRows: 500)
            DispatchQueue.main.async {
                self?.applyQueryResult(res)
            }
        }
    }

    private func applyQueryResult(_ res: DBQueryResult) {
        lastResult = res
        guard res.ok else {
            queryStatusLabel.stringValue = "Error (\(res.elapsedMs)ms): \(res.error)"
            queryStatusLabel.textColor = .systemRed
            resultTableScroll.isHidden = true
            resultRawScroll.isHidden = false
            resultRawView.string = res.error
            return
        }
        if !res.columns.isEmpty {
            for col in resultTable.tableColumns.reversed() {
                resultTable.removeTableColumn(col)
            }
            for colName in res.columns {
                let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(colName))
                col.title = colName
                col.minWidth = 80
                col.width = 140
                resultTable.addTableColumn(col)
            }
            resultTable.reloadData()
            resultTableScroll.isHidden = false
            resultRawScroll.isHidden = true
            queryStatusLabel.stringValue = "\(res.rows.count) row(s)\(res.truncated ? " (truncated)" : "") · \(res.elapsedMs)ms"
            queryStatusLabel.textColor = .systemGreen
        } else {
            resultTableScroll.isHidden = true
            resultRawScroll.isHidden = false
            resultRawView.string = res.rawOutput.isEmpty ? "(OK — no rows returned)" : res.rawOutput
            queryStatusLabel.stringValue = "OK · \(res.elapsedMs)ms"
            queryStatusLabel.textColor = .systemGreen
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        return lastResult?.rows.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let res = lastResult,
              let colId = tableColumn?.identifier.rawValue,
              let colIdx = res.columns.firstIndex(of: colId),
              row < res.rows.count else {
            return nil
        }
        let val = colIdx < res.rows[row].count ? res.rows[row][colIdx] : ""
        let tf = NSTextField(labelWithString: val)
        tf.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        tf.lineBreakMode = .byTruncatingTail
        return tf
    }

    private func buildSchemaPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10

        let topBar = NSStackView()
        topBar.orientation = .horizontal
        topBar.spacing = 8
        schemaConnPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        schemaConnPopup.target = self
        schemaConnPopup.action = #selector(reloadSchemaTables)
        schemaConnPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        let refreshBtn = makeActionButton("Refresh", symbol: "arrow.clockwise", controlSize: .small) { [weak self] in
            self?.reloadSchemaTables()
        }
        let previewBtn = makeActionButton("Preview 50 Rows", symbol: "tablecells", controlSize: .small, accent: true) { [weak self] in
            guard let self = self, !self.selectedSchemaTable.isEmpty,
                  let conn = self.selectedConnection(from: self.schemaConnPopup) else { return }
            let sql: String
            switch conn.engine {
            case .mysql: sql = "SELECT * FROM `\(self.selectedSchemaTable)` LIMIT 50;"
            case .redis: sql = "SCAN 0 COUNT 50"
            default: sql = "SELECT * FROM \"\(self.selectedSchemaTable)\" LIMIT 50;"
            }
            if let idx = DBConnectionStore.shared.connections.firstIndex(where: { $0.id == conn.id }) {
                self.queryConnPopup.selectItem(at: idx)
            }
            self.sqlTextView.string = sql
            self.modeSegmented.selectedSegment = 0
            self.onModeChanged()
            self.runQueryFromUI()
        }
        let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)
        topBar.addArrangedSubview(schemaConnPopup)
        topBar.addArrangedSubview(refreshBtn)
        topBar.addArrangedSubview(sp)
        topBar.addArrangedSubview(previewBtn)

        let split = NSStackView()
        split.orientation = .horizontal
        split.alignment = .top
        split.spacing = 12

        tablesListStack = NSStackView()
        tablesListStack.translatesAutoresizingMaskIntoConstraints = false
        tablesListStack.orientation = .vertical
        tablesListStack.alignment = .leading
        tablesListStack.spacing = 4
        let listScroll = NSScrollView()
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .bezelBorder
        listScroll.documentView = tablesListStack
        listScroll.widthAnchor.constraint(equalToConstant: 220).isActive = true
        tablesListStack.widthAnchor.constraint(equalTo: listScroll.widthAnchor, constant: -8).isActive = true

        let (detailScroll, detailTV) = makeMonospaceEditor(editable: false, initial: "Select a table on the left to inspect its schema.")
        schemaDetailView = detailTV

        split.addArrangedSubview(listScroll)
        split.addArrangedSubview(detailScroll)

        root.addArrangedSubview(topBar)
        topBar.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        root.addArrangedSubview(split)
        split.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        listScroll.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true
        detailScroll.heightAnchor.constraint(equalTo: split.heightAnchor).isActive = true

        schemaPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: schemaPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: schemaPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: schemaPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: schemaPane.bottomAnchor)
        ])
    }

    @objc private func reloadSchemaTables() {
        guard let stack = tablesListStack else { return }
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        guard let conn = selectedConnection(from: schemaConnPopup) else {
            schemaDetailView?.string = "Add a database connection in the Connections tab."
            return
        }
        schemaDetailView?.string = "Loading tables from \(conn.name)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = DatabaseEngine.listTables(conn: conn)
            DispatchQueue.main.async {
                guard let self = self else { return }
                for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
                guard res.ok else {
                    self.schemaDetailView.string = "Error: \(res.error)"
                    return
                }
                if conn.engine == .redis {
                    self.schemaDetailView.string = res.rawOutput
                    return
                }
                let tableColIdx: Int = (conn.engine == .postgres) ? 1 : 0
                let names = res.rows.compactMap { $0.count > tableColIdx ? $0[tableColIdx] : nil }
                if names.isEmpty {
                    let lbl = NSTextField(labelWithString: "(No tables)")
                    lbl.textColor = .secondaryLabelColor
                    stack.addArrangedSubview(lbl)
                    self.schemaDetailView.string = "No tables found."
                    return
                }
                for name in names {
                    let btn = makeActionButton(name, symbol: "tablecells", controlSize: .small) { [weak self] in
                        self?.inspectTable(conn: conn, tableName: name)
                    }
                    stack.addArrangedSubview(btn)
                    btn.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -8).isActive = true
                }
                self.schemaDetailView.string = "Found \(names.count) table(s). Click one to inspect columns & types."
            }
        }
    }

    private func inspectTable(conn: DBConnection, tableName: String) {
        selectedSchemaTable = tableName
        schemaDetailView.string = "Loading schema for \(tableName)…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let res = DatabaseEngine.describeSchema(conn: conn, table: tableName)
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.schemaDetailView.string = res.ok
                    ? res.asMarkdownTable(title: "### \(tableName) (\(res.elapsedMs)ms)")
                    : "Error: \(res.error)"
            }
        }
    }

    private func buildConnectionsPane() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 8
        form.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)

        let row1 = NSStackView(); row1.orientation = .horizontal; row1.spacing = 8
        connEnginePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for e in DBEngineKind.allCases { connEnginePopup.addItem(withTitle: e.displayName) }
        connEnginePopup.target = self
        connEnginePopup.action = #selector(onConnEngineChanged)
        connNameField = NSTextField(); connNameField.placeholderString = "Connection name (e.g. local-pg)"
        connNameField.setContentHuggingPriority(.init(1), for: .horizontal)
        driverStatusLabel = NSTextField(labelWithString: "")
        driverStatusLabel.font = NSFont.systemFont(ofSize: 11.5)
        driverStatusLabel.textColor = .secondaryLabelColor
        row1.addArrangedSubview(connEnginePopup)
        row1.addArrangedSubview(connNameField)
        row1.addArrangedSubview(driverStatusLabel)

        let row2 = NSStackView(); row2.orientation = .horizontal; row2.spacing = 8
        connHostField = NSTextField(); connHostField.placeholderString = "Host (localhost)"
        connPortField = NSTextField(); connPortField.placeholderString = "Port"
        connPortField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        connDBField = NSTextField(); connDBField.placeholderString = "Database"
        connUserField = NSTextField(); connUserField.placeholderString = "Username"
        row2.addArrangedSubview(connHostField)
        row2.addArrangedSubview(connPortField)
        row2.addArrangedSubview(connDBField)
        row2.addArrangedSubview(connUserField)

        let row3 = NSStackView(); row3.orientation = .horizontal; row3.spacing = 8
        connSQLiteField = NSTextField(); connSQLiteField.placeholderString = "/path/to/database.sqlite"
        connSQLiteField.setContentHuggingPriority(.init(1), for: .horizontal)
        connBrowseBtn = makeActionButton("Browse…", symbol: "folder", controlSize: .small) { [weak self] in
            let p = NSOpenPanel()
            p.canChooseFiles = true
            p.canChooseDirectories = false
            p.allowsMultipleSelection = false
            if p.runModal() == .OK, let url = p.url {
                self?.connSQLiteField.stringValue = url.path
            }
        }
        row3.addArrangedSubview(connSQLiteField)
        row3.addArrangedSubview(connBrowseBtn)

        let row4 = NSStackView(); row4.orientation = .horizontal; row4.spacing = 10
        connSecretField = NSSecureTextField()
        connSecretField.placeholderString = "Password or full URI (stored in Keychain)"
        connSecretField.setContentHuggingPriority(.init(1), for: .horizontal)
        connURICheck = NSButton(checkboxWithTitle: "Secret is full URI", target: nil, action: nil)
        connReadOnlyCheck = NSButton(checkboxWithTitle: "Read-Only (Safe)", target: nil, action: nil)
        connReadOnlyCheck.state = .on
        let saveBtn = makeActionButton("Save Connection", symbol: "checkmark.circle.fill", accent: true) { [weak self] in
            self?.saveConnectionFromUI()
        }
        row4.addArrangedSubview(connSecretField)
        row4.addArrangedSubview(connURICheck)
        row4.addArrangedSubview(connReadOnlyCheck)
        row4.addArrangedSubview(saveBtn)

        for r in [row1, row2, row3, row4] {
            form.addArrangedSubview(r)
            r.widthAnchor.constraint(equalTo: form.widthAnchor, constant: -28).isActive = true
        }

        let card = makeGlassCardBox(highlighted: false, innerStack: form)
        root.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        connsListStack = NSStackView()
        connsListStack.translatesAutoresizingMaskIntoConstraints = false
        connsListStack.orientation = .vertical
        connsListStack.alignment = .leading
        connsListStack.spacing = 6
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = connsListStack
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        connsListStack.widthAnchor.constraint(equalTo: scroll.widthAnchor).isActive = true

        connsPane.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: connsPane.topAnchor),
            root.leadingAnchor.constraint(equalTo: connsPane.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: connsPane.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: connsPane.bottomAnchor)
        ])
        onConnEngineChanged()
    }

    @objc private func onConnEngineChanged() {
        let engine = DBEngineKind.allCases[max(0, connEnginePopup.indexOfSelectedItem)]
        let isSQLite = (engine == .sqlite)
        connSQLiteField.isEnabled = isSQLite
        connBrowseBtn.isEnabled = isSQLite
        connHostField.isEnabled = !isSQLite
        connPortField.isEnabled = !isSQLite
        connDBField.isEnabled = !isSQLite
        connUserField.isEnabled = !isSQLite && engine != .redis
        connSecretField.isEnabled = !isSQLite
        connURICheck.isEnabled = !isSQLite && engine != .mysql
        if connPortField.stringValue.isEmpty && engine.defaultPort > 0 {
            connPortField.placeholderString = String(engine.defaultPort)
        }
        if let path = DatabaseEngine.driverPath(for: engine) {
            driverStatusLabel.stringValue = "Driver ready: \(path)"
            driverStatusLabel.textColor = .systemGreen
        } else {
            driverStatusLabel.stringValue = "Missing CLI — run: \(engine.installHint)"
            driverStatusLabel.textColor = .systemOrange
        }
    }

    private func saveConnectionFromUI() {
        let engine = DBEngineKind.allCases[max(0, connEnginePopup.indexOfSelectedItem)]
        let name = connNameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let conn = DBConnection(
            id: editingConnId ?? UUID().uuidString,
            name: name,
            engine: engine,
            host: connHostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(connPortField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) ?? engine.defaultPort,
            database: connDBField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            username: connUserField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            sqlitePath: connSQLiteField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            readOnly: connReadOnlyCheck.state == .on,
            useURI: connURICheck.state == .on
        )
        let sec = connSecretField.stringValue
        do {
            try DBConnectionStore.shared.upsert(conn, secret: sec.isEmpty ? nil : sec)
            editingConnId = nil
            connNameField.stringValue = ""
            connSecretField.stringValue = ""
            reload()
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not save connection"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    private func reloadConnectionsList() {
        guard let stack = connsListStack else { return }
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        let items = DBConnectionStore.shared.connections
        if items.isEmpty {
            let empty = NSTextField(labelWithString: "No database connections saved yet.")
            empty.textColor = .secondaryLabelColor
            stack.addArrangedSubview(empty)
            return
        }
        for c in items {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.edgeInsets = NSEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)

            let nameLbl = NSTextField(labelWithString: c.name)
            nameLbl.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            let meta = NSTextField(labelWithString: "\(c.engine.displayName) · \(c.summaryLocation)\(c.readOnly ? " · Read-Only" : "")")
            meta.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            meta.textColor = .secondaryLabelColor
            meta.lineBreakMode = .byTruncatingMiddle
            meta.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            let sp = NSView(); sp.setContentHuggingPriority(.init(1), for: .horizontal)

            let testBtn = makeActionButton("Test", symbol: "bolt.fill", controlSize: .small) {
                let testSQL = c.engine == .redis ? "PING" : "SELECT 1;"
                DispatchQueue.global(qos: .userInitiated).async {
                    let res = DatabaseEngine.executeQuery(conn: c, query: testSQL, maxRows: 5)
                    DispatchQueue.main.async {
                        let a = NSAlert()
                        a.alertStyle = res.ok ? .informational : .warning
                        a.messageText = res.ok ? "Connected to \(c.name)" : "Connection failed"
                        a.informativeText = res.ok ? "Succeeded in \(res.elapsedMs)ms." : res.error
                        a.runModal()
                    }
                }
            }
            let editBtn = makeActionButton("Edit", symbol: "pencil", controlSize: .small) { [weak self] in
                guard let self = self else { return }
                self.editingConnId = c.id
                self.connNameField.stringValue = c.name
                if let idx = DBEngineKind.allCases.firstIndex(of: c.engine) {
                    self.connEnginePopup.selectItem(at: idx)
                }
                self.connHostField.stringValue = c.host
                self.connPortField.stringValue = c.port > 0 ? String(c.port) : ""
                self.connDBField.stringValue = c.database
                self.connUserField.stringValue = c.username
                self.connSQLiteField.stringValue = c.sqlitePath
                self.connReadOnlyCheck.state = c.readOnly ? .on : .off
                self.connURICheck.state = c.useURI ? .on : .off
                self.onConnEngineChanged()
            }
            let rmBtn = makeActionButton("Delete", symbol: "trash", controlSize: .small) {
                DBConnectionStore.shared.delete(id: c.id)
            }
            row.addArrangedSubview(nameLbl)
            row.addArrangedSubview(meta)
            row.addArrangedSubview(sp)
            row.addArrangedSubview(testBtn)
            row.addArrangedSubview(editBtn)
            row.addArrangedSubview(rmBtn)
            let box = makeGlassCardBox(highlighted: false, innerStack: row)
            stack.addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

// MARK: - 6. Router Action Dispatcher for DevTools (`@@api`, `@@ws`, `@@db-*`)

func handleDevToolsFrame(_ ctx: FrameContext, allowInteractivePrompt: Bool) -> FrameOutcome? {
    let spec = ctx.rawRest.isEmpty ? ctx.target : ctx.rawRest

    switch ctx.kind {
    case "api-secrets":
        let names = APISecretVault.listNames()
        let body = names.isEmpty
            ? "(no secrets stored — add keys in Clip Dump → Settings → API Secrets)"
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
        if ctx.dryRun {
            logActionOk(badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "API", target: "dry-run \(req.method) \(req.url)", detail: "skipped")
        }
        if isMutating || ctx.tag.lowercased() == "confirm" {
            guard NativeLifeBridge.confirmWithScrollablePreview(
                title: L10n.t("Send \(req.method) API Request?", "Envoyer la requête API \(req.method) ?"),
                subtitle: req.url,
                body: APIClientEngine.formatRequestAsFrame(req),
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

    case "db-list":
        let conns = DBConnectionStore.shared.connections
        let body = conns.isEmpty
            ? "(no database connections — add one in Clip Dump → Database)"
            : conns.map { "- **\($0.name)** (`\($0.engine.displayName)`) · `\($0.summaryLocation)`\($0.readOnly ? " · read-only" : "")" }.joined(separator: "\n")
        let payload = "# DB CONNECTIONS (\(conns.count))\n\n\(body)"
        logActionOk(badge: "DB", target: "\(conns.count) connection(s)", detail: "copied")
        return FrameOutcome(ok: true, badge: "DB", target: "\(conns.count) connection(s)", detail: "copied", clipboardOutput: payload)

    case "db-tables":
        guard let conn = DBConnectionStore.shared.find(query: spec) else {
            let msg = "database connection not found: '\(spec)' (use `@@db-list`)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let res = DatabaseEngine.listTables(conn: conn)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        let payload = res.asMarkdownTable(title: "# DB TABLES: \(conn.name) (\(conn.engine.displayName) · \(res.elapsedMs)ms)")
        logActionOk(badge: "DB", target: "\(conn.name) tables", detail: "copied")
        return FrameOutcome(ok: true, badge: "DB", target: "\(conn.name) tables", detail: "copied", clipboardOutput: payload)

    case "db-schema":
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let connName = parts.first ?? ""
        let tableName = parts.count >= 2 ? parts[1] : nil
        guard let conn = DBConnectionStore.shared.find(query: connName) else {
            let msg = "database connection not found: '\(connName)' (use `@@db-list`)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let res = DatabaseEngine.describeSchema(conn: conn, table: tableName)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        let heading = "# DB SCHEMA: \(conn.name)" + (tableName.map { " · \($0)" } ?? "") + " (\(res.elapsedMs)ms)"
        let payload = res.asMarkdownTable(title: heading)
        logActionOk(badge: "DB", target: "\(conn.name) schema", detail: "copied")
        return FrameOutcome(ok: true, badge: "DB", target: "\(conn.name) schema", detail: "copied", clipboardOutput: payload)

    case "db-query":
        let connName = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let conn = DBConnectionStore.shared.find(query: connName) else {
            let msg = "database connection not found: '\(connName)' (use `@@db-list`)"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let sql = ctx.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sql.isEmpty else {
            let msg = "db-query requires SQL / command in the frame body"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        let isMutating = DatabaseEngine.isMutatingQuery(sql, engine: conn.engine)
        if isMutating && conn.readOnly {
            let msg = "blocked mutating query on read-only connection '\(conn.name)'"
            logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
        }
        if ctx.dryRun {
            logActionOk(badge: "DB", target: "dry-run \(conn.name)", detail: "skipped")
            return FrameOutcome(ok: true, badge: "DB", target: "dry-run \(conn.name)", detail: "skipped")
        }
        if isMutating || ctx.tag.lowercased() == "confirm" {
            guard NativeLifeBridge.confirmWithScrollablePreview(
                title: L10n.t("Run Write Query on \(conn.name)?", "Exécuter une requête d'écriture sur \(conn.name) ?"),
                subtitle: "\(conn.engine.displayName) · \(conn.summaryLocation)",
                body: sql,
                confirmLabel: L10n.t("Run Query", "Exécuter"),
                allowInteractive: allowInteractivePrompt
            ) else {
                let msg = "cancelled by user"
                logActionErr(index: ctx.index, digest: ctx.digest, msg: msg)
                return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: msg)
            }
        }
        let res = DatabaseEngine.executeQuery(conn: conn, query: sql, maxRows: 100)
        guard res.ok else {
            logActionErr(index: ctx.index, digest: ctx.digest, msg: res.error)
            return FrameOutcome(ok: false, badge: "ERROR", target: ctx.kind, detail: res.error)
        }
        let header = "# DB QUERY: \(conn.name) (\(res.rows.count) row(s) · \(res.elapsedMs)ms)"
        let payload = ctx.tag.lowercased() == "json"
            ? "\(header)\n\n```json\n\(res.asJSONString())\n```"
            : res.asMarkdownTable(title: header)
        logActionOk(badge: "DB", target: "\(conn.name) (\(res.rows.count) rows)", detail: "copied")
        return FrameOutcome(ok: true, badge: "DB", target: "\(conn.name) (\(res.rows.count) rows)", detail: "copied", clipboardOutput: payload)

    default:
        return nil
    }
}
