import Foundation
import AppKit
import Security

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

}
