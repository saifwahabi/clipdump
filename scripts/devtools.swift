// ./scripts/devtools.swift
// DevTools Suite: API/WebSocket Engine (`@@api`, `@@api-secrets`, `@@ws`) + macOS Keychain Secret Vault
// Zero-idle native Swift + URLSession + Security.framework.
// Compile together with clipdump.swift and life.swift.

import Foundation
import AppKit
import Security

let devToolsReadKinds: Set<String> = [
    "api", "api-secrets", "ws"
]

extension Notification.Name {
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
            throw NSError(domain: "APISecretVault", code: 1, userInfo: [NSLocalizedDescriptionKey: "Key name must use letters, numbers, _, ., or -"])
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

// MARK: - 3. Router Action Dispatcher (`@@api`, `@@api-secrets`, `@@ws`)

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

    default:
        return nil
    }
}
