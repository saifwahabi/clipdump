import Foundation

struct ActionChangeItem: Codable {
    let label: String
    let before: String
    let after: String
}

struct RouterEventAction: Codable {
    let badge: String
    let kind: String
    let target: String
    let detail: String
    let ok: Bool
    let changes: [ActionChangeItem]
    let backupId: String
    let wasNewFile: Bool

    init(
        badge: String,
        kind: String,
        target: String,
        detail: String,
        ok: Bool,
        changes: [ActionChangeItem] = [],
        backupId: String = "",
        wasNewFile: Bool = false
    ) {
        self.badge = badge
        self.kind = kind
        self.target = target
        self.detail = detail
        self.ok = ok
        self.changes = changes
        self.backupId = backupId
        self.wasNewFile = wasNewFile
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.badge = try c.decode(String.self, forKey: .badge)
        self.kind = try c.decode(String.self, forKey: .kind)
        self.target = try c.decode(String.self, forKey: .target)
        self.detail = try c.decode(String.self, forKey: .detail)
        self.ok = try c.decode(Bool.self, forKey: .ok)
        self.changes = try c.decodeIfPresent([ActionChangeItem].self, forKey: .changes) ?? []
        self.backupId = try c.decodeIfPresent(String.self, forKey: .backupId) ?? ""
        self.wasNewFile = try c.decodeIfPresent(Bool.self, forKey: .wasNewFile) ?? false
    }
}

struct RouterEvent: Codable {
    let id: String
    let timestamp: Date
    let projectName: String
    let projectPath: String
    let sourceApp: String
    let status: String // "written", "copied", "error", "ignored", "dry-run"
    let summary: String
    let actions: [RouterEventAction]
    let rawPreview: String
}

final class EventHistoryStore {
    static let shared = EventHistoryStore()

    private let fileURL: URL
    private let maxInMemory = 500
    private let queue = DispatchQueue(label: "clipboard-router.events")
    private var _events: [RouterEvent] = []

    var events: [RouterEvent] {
        return queue.sync { _events }
    }

    init() {
        self.fileURL = appSupportDirectory().appendingPathComponent("events.jsonl")
        load()
    }

    func load() {
        queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path),
                  let content = try? String(contentsOf: fileURL, encoding: .utf8) else {
                _events = []
                return
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            var loaded: [RouterEvent] = []
            for line in content.components(separatedBy: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                if let data = line.data(using: .utf8), let ev = try? decoder.decode(RouterEvent.self, from: data) {
                    loaded.append(ev)
                }
            }
            _events = Array(loaded.reversed().prefix(maxInMemory))
        }
    }

    func append(_ event: RouterEvent) {
        queue.sync {
            _events.insert(event, at: 0)
            if _events.count > maxInMemory {
                _events = Array(_events.prefix(maxInMemory))
            }

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(event), var line = String(data: data, encoding: .utf8) {
                line.append("\n")
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    handle.seekToEndOfFile()
                    handle.write(Data(line.utf8))
                    handle.closeFile()
                } else {
                    try? line.write(to: fileURL, atomically: true, encoding: .utf8)
                }
            }
        }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerEventsDidChange, object: nil)
        }
    }

    func clear() {
        queue.sync {
            _events.removeAll()
            try? "".write(to: fileURL, atomically: true, encoding: .utf8)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .routerEventsDidChange, object: nil)
        }
    }
}
