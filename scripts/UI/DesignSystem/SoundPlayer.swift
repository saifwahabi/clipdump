import Foundation
import AppKit
import QuartzCore

final class RouterSoundPlayer {
    static let shared = RouterSoundPlayer()

    private var sounds: [RouterState: NSSound] = [:]
    private var lastState: RouterState?
    private var lastPlayedAt: TimeInterval = 0

    init() {
        let mapping: [(RouterState, String)] = [
            (.running, "Tink"),
            (.success, "Glass"),
            (.copied,  "Pop"),
            (.error,   "Basso")
        ]
        for (state, name) in mapping {
            if let s = NSSound(named: NSSound.Name(name)) {
                s.volume = state == .running ? 0.65 : 0.75
                sounds[state] = s
            }
        }
    }

    func play(for state: RouterState) {
        guard CommandSettingsStore.shared.settings.soundEnabled else { return }
        guard state == .running || state == .success || state == .copied || state == .error else { return }

        let now = CACurrentMediaTime()
        if lastState == state && (now - lastPlayedAt) < 0.6 {
            return
        }
        lastState = state
        lastPlayedAt = now

        guard let sound = sounds[state] else { return }
        let playBlock = {
            sound.stop()
            sound.currentTime = 0
            sound.play()
        }
        if Thread.isMainThread {
            playBlock()
        } else {
            DispatchQueue.main.async { playBlock() }
        }
    }
}
