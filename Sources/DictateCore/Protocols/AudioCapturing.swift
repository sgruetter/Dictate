import Foundation

public struct AudioInputDevice: Identifiable, Hashable, Sendable {
    public let uid: String
    public let name: String
    public let isDefault: Bool

    public var id: String { uid }

    public init(uid: String, name: String, isDefault: Bool = false) {
        self.uid = uid
        self.name = name
        self.isDefault = isDefault
    }
}

public struct AudioCaptureSnapshot: Equatable, Sendable {
    /// Count of 16 kHz mono samples discarded by earlier trims in the active capture session.
    public let baseSampleOffset: Int
    /// Uncommitted 16 kHz mono Float32 PCM samples starting at `baseSampleOffset`.
    public var samples: [Float]

    public var endSampleOffset: Int {
        baseSampleOffset + samples.count
    }

    public init(baseSampleOffset: Int = 0, samples: [Float]) {
        self.baseSampleOffset = baseSampleOffset
        self.samples = samples
    }
}

public protocol AudioCapturing: Sendable {
    func availableInputDevices() async -> [AudioInputDevice]
    func startCapture(
        deviceUID: String?,
        onMeter: @escaping @Sendable (AudioMeterSample) -> Void
    ) async throws
    /// Returns the number of uncommitted 16 kHz samples currently buffered.
    func bufferedSampleCount() async -> Int
    /// Returns a non-destructive copy of currently uncommitted 16 kHz samples.
    func snapshotSamples() async -> AudioCaptureSnapshot
    /// Discards and zeros buffered samples strictly before `absoluteOffset`.
    func trimCapturedSamples(throughAbsoluteOffset absoluteOffset: Int) async
    /// Stops capturing and returns remaining uncommitted 16 kHz mono Float32 PCM samples.
    func stopCapture() async -> [Float]
    func cancelCapture() async
}
