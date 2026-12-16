import AppKit
import DictateCore
import Foundation

@MainActor
public final class SystemSoundPlayer: SoundFeedbackPlaying {
    private var cache: [SoundCue: NSSound] = [:]

    public init() {}

    public func play(_ cue: SoundCue) async {
        let sound: NSSound?
        if let cached = cache[cue] {
            sound = cached
        } else {
            let loaded = NSSound(contentsOfFile: soundPath(for: cue), byReference: true)
            loaded?.volume = 0.35
            cache[cue] = loaded
            sound = loaded
        }
        sound?.stop()
        sound?.play()
    }

    private func soundPath(for cue: SoundCue) -> String {
        switch cue {
        case .start:
            return "/System/Library/Sounds/Tink.aiff"
        case .stop:
            return "/System/Library/Sounds/Pop.aiff"
        case .cancel:
            return "/System/Library/Sounds/Bottle.aiff"
        case .error:
            return "/System/Library/Sounds/Basso.aiff"
        }
    }
}
