import Foundation
import AppKit
import Security

extension APIClientEngine {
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
