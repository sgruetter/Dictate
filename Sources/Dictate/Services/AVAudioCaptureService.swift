import AVFoundation
import CoreAudio
import DictateCore
import Foundation
import os

public enum AudioCaptureError: LocalizedError, Sendable {
    case invalidInputFormat
    case converterCreationFailed
    case audioUnitUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat:
            return "The selected microphone reported an unsupported audio format."
        case .converterCreationFailed:
            return "Could not initialize the 16 kHz audio resampler."
        case .audioUnitUnavailable:
            return "Could not access the microphone hardware unit."
        }
    }
}

private final class SampleAccumulator: Sendable {
    // Cap continuous recording at 30 minutes of 16 kHz mono audio (~115 MB) to bound memory use.
    private static let maxSamples = 16_000 * 60 * 30
    private let samples = OSAllocatedUnfairLock<[Float]>(initialState: [])

    func append(_ buffer: UnsafeBufferPointer<Float>) {
        samples.withLockUnchecked { storage in
            let remaining = Self.maxSamples - storage.count
            guard remaining > 0 else {
                return
            }
            if buffer.count <= remaining {
                storage.append(contentsOf: buffer)
            } else {
                storage.append(contentsOf: buffer.prefix(remaining))
            }
        }
    }

    func drain() -> [Float] {
        samples.withLock { storage in
            let copy = storage
            SecureMemory.zero(&storage)
            return copy
        }
    }

    func discard() {
        samples.withLock { storage in
            SecureMemory.zero(&storage)
        }
    }
}

/// Throttles meter callbacks from the audio render thread to ~20 Hz so the UI is not flooded.
private final class LevelThrottle: Sendable {
    private static let minInterval: Duration = .milliseconds(50)
    private let lastEmit = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)

    func shouldEmit() -> Bool {
        let now = ContinuousClock.now
        return lastEmit.withLock { previous in
            if let previous, previous.duration(to: now) < Self.minInterval {
                return false
            }
            previous = now
            return true
        }
    }
}

private final class AudioTapSession {
    let engine: AVAudioEngine
    let accumulator: SampleAccumulator

    init(engine: AVAudioEngine, accumulator: SampleAccumulator) {
        self.engine = engine
        self.accumulator = accumulator
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

public actor AVAudioCaptureService: AudioCapturing {
    private static let targetSampleRate: Double = 16_000
    private var activeSession: AudioTapSession?

    public init() {}

    public func availableInputDevices() async -> [AudioInputDevice] {
        Self.enumerateInputDevices()
    }

    public func startCapture(
        deviceUID: String?,
        onLevel: @escaping @Sendable (Float) -> Void
    ) async throws {
        if let existing = activeSession {
            existing.stop()
            existing.accumulator.discard()
            activeSession = nil
        }

        let engine = AVAudioEngine()
        if let deviceUID, !deviceUID.isEmpty, let deviceID = Self.audioDeviceID(forUID: deviceUID) {
            // Fall back cleanly to the system default microphone if the saved device disconnected.
            try? Self.bindInputDevice(deviceID, to: engine)
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }

        guard
            let targetFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.targetSampleRate,
                channels: 1,
                interleaved: false
            )
        else {
            throw AudioCaptureError.converterCreationFailed
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterCreationFailed
        }

        let accumulator = SampleAccumulator()
        let levelThrottle = LevelThrottle()
        let ratio = Self.targetSampleRate / inputFormat.sampleRate
        let initialCapacity = max(AVAudioFrameCount(4_096 * ratio) + 256, 1_024)
        let reusableBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: initialCapacity)
        // Lock-protected handoff for passing non-Sendable AVAudioPCMBuffer into AVAudioConverterInputBlock.
        let pendingInput = OSAllocatedUnfairLock<AVAudioPCMBuffer?>(uncheckedState: nil)

        inputNode.installTap(onBus: 0, bufferSize: 1_024, format: inputFormat) { buffer, _ in
            let estimatedFrames = max(AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64, 256)
            let convertedBuffer: AVAudioPCMBuffer
            if let reusableBuffer, reusableBuffer.frameCapacity >= estimatedFrames {
                reusableBuffer.frameLength = 0
                convertedBuffer = reusableBuffer
            } else if let allocated = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: estimatedFrames) {
                convertedBuffer = allocated
            } else {
                return
            }

            var conversionError: NSError?
            pendingInput.withLockUnchecked { $0 = buffer }
            defer { pendingInput.withLockUnchecked { $0 = nil } }
            let status = converter.convert(to: convertedBuffer, error: &conversionError) { _, outStatus in
                let nextBuffer = pendingInput.withLockUnchecked { stored -> AVAudioPCMBuffer? in
                    defer { stored = nil }
                    return stored
                }
                guard let nextBuffer else {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return nextBuffer
            }

            guard status != .error, conversionError == nil else {
                converter.reset()
                return
            }
            let frameCount = Int(convertedBuffer.frameLength)
            guard frameCount > 0, let channelData = convertedBuffer.floatChannelData?[0] else {
                return
            }

            let pointer = UnsafeBufferPointer(start: channelData, count: frameCount)
            accumulator.append(pointer)

            guard levelThrottle.shouldEmit() else {
                return
            }
            var sumSquares: Float = 0
            for sample in pointer {
                sumSquares += sample * sample
            }
            let rms = sqrt(sumSquares / Float(frameCount))
            let normalizedLevel = min(max(sqrt(rms) * 2.5, 0), 1)
            onLevel(normalizedLevel)
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            accumulator.discard()
            throw error
        }
        activeSession = AudioTapSession(engine: engine, accumulator: accumulator)
    }

    public func stopCapture() async -> [Float] {
        guard let session = activeSession else {
            return []
        }
        activeSession = nil
        session.stop()
        return session.accumulator.drain()
    }

    public func cancelCapture() async {
        guard let session = activeSession else {
            return
        }
        activeSession = nil
        session.stop()
        session.accumulator.discard()
    }

    private static func bindInputDevice(_ deviceID: AudioDeviceID, to engine: AVAudioEngine) throws {
        guard let audioUnit = engine.inputNode.audioUnit else {
            throw AudioCaptureError.audioUnitUnavailable
        }
        var mutableDeviceID = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard status == noErr else {
            throw AudioCaptureError.audioUnitUnavailable
        }
    }

    private static func enumerateInputDevices() -> [AudioInputDevice] {
        let defaultID = defaultInputDeviceID()
        let deviceIDs = allAudioDeviceIDs()
        var devices: [AudioInputDevice] = []

        for deviceID in deviceIDs where hasInputChannels(deviceID) {
            guard let uid = stringProperty(kAudioDevicePropertyDeviceUID, on: deviceID),
                let name = stringProperty(kAudioObjectPropertyName, on: deviceID)
            else {
                continue
            }
            devices.append(AudioInputDevice(uid: uid, name: name, isDefault: deviceID == defaultID))
        }

        return devices.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault {
                return lhs.isDefault
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func audioDeviceID(forUID targetUID: String) -> AudioDeviceID? {
        for deviceID in allAudioDeviceIDs() where hasInputChannels(deviceID) {
            if stringProperty(kAudioDevicePropertyDeviceUID, on: deviceID) == targetUID {
                return deviceID
            }
        }
        return nil
    }

    private static func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else {
            return []
        }

        let capacity = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: capacity)
        let dataStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )
        guard dataStatus == noErr else {
            return []
        }
        let actualCount = min(capacity, Int(dataSize) / MemoryLayout<AudioDeviceID>.size)
        return Array(deviceIDs.prefix(actualCount))
    }

    private static func defaultInputDeviceID() -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(0)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceID
        )
        return status == noErr ? deviceID : 0
    }

    private static func hasInputChannels(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize > 0 else {
            return false
        }

        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawBuffer)
        guard status == noErr else {
            return false
        }

        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        )
        for audioBuffer in bufferList where audioBuffer.mNumberChannels > 0 {
            return true
        }
        return false
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, on deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &value)
        guard status == noErr, let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }
}
