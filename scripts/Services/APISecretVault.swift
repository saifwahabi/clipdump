import Foundation
import AppKit
import Security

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
