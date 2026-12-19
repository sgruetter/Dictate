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

public protocol AudioCapturing: Sendable {
    func availableInputDevices() async -> [AudioInputDevice]
    func startCapture(
        deviceUID: String?,
        onMeter: @escaping @Sendable (AudioMeterSample) -> Void
    ) async throws
    /// Stops capturing and returns 16 kHz mono Float32 PCM samples.
    func stopCapture() async -> [Float]
    func cancelCapture() async
}
