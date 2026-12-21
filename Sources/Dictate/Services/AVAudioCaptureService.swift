import AVFoundation
import AudioToolbox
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
    private struct Storage: Sendable {
        var baseSampleOffset: Int = 0
        var samples: [Float]
    }

    // Cap uncommitted audio at 30 minutes of 16 kHz mono PCM (~115 MB) to bound memory use.
    private static let maxSamples = 16_000 * 60 * 30
    // Preallocate 30 seconds of 16 kHz audio to avoid heap reallocations during typical utterances.
    private static let initialCapacity = 16_000 * 30
    private let state: OSAllocatedUnfairLock<Storage>

    init() {
        var buffer: [Float] = []
        buffer.reserveCapacity(Self.initialCapacity)
        self.state = OSAllocatedUnfairLock(initialState: Storage(samples: buffer))
    }

    func append(_ buffer: UnsafeBufferPointer<Float>) {
        state.withLockUnchecked { storage in
            let remaining = Self.maxSamples - storage.samples.count
            guard remaining > 0 else {
                return
            }
            if buffer.count <= remaining {
                storage.samples.append(contentsOf: buffer)
            } else {
                storage.samples.append(contentsOf: buffer.prefix(remaining))
            }
        }
    }

    func bufferedCount() -> Int {
        state.withLock { $0.samples.count }
    }

    func snapshot() -> AudioCaptureSnapshot {
        // Allocate outside the lock so CoreAudio's render thread is never forced into a CoW copy on next append.
        let estimated = bufferedCount()
        var copy = [Float](repeating: 0, count: max(1, estimated + 4_096))
        let result: (baseOffset: Int, count: Int, fallbackCopy: [Float]?) = state.withLockUnchecked { storage in
            let count = storage.samples.count
            guard count > 0 else {
                return (storage.baseSampleOffset, 0, nil)
            }
            if count <= copy.count {
                storage.samples.withUnsafeBufferPointer { source in
                    copy.withUnsafeMutableBufferPointer { dest in
                        if let srcBase = source.baseAddress, let dstBase = dest.baseAddress {
                            dstBase.update(from: srcBase, count: count)
                        }
                    }
                }
                return (storage.baseSampleOffset, count, nil)
            }
            // Rare fallback if capture outgrew the preallocation window between locks.
            var grown: [Float] = []
            grown.reserveCapacity(count)
            grown.append(contentsOf: storage.samples)
            return (storage.baseSampleOffset, count, grown)
        }
        if let fallbackCopy = result.fallbackCopy {
            return AudioCaptureSnapshot(baseSampleOffset: result.baseOffset, samples: fallbackCopy)
        }
        if result.count < copy.count {
            copy.removeLast(copy.count - result.count)
        }
        return AudioCaptureSnapshot(baseSampleOffset: result.baseOffset, samples: copy)
    }

    func trim(throughAbsoluteOffset absoluteOffset: Int) {
        // Preallocate the replacement buffer and zero the discarded buffer outside the render-thread lock.
        let estimated = bufferedCount()
        var replacement: [Float] = []
        replacement.reserveCapacity(max(Self.initialCapacity, estimated))
        let discarded: [Float]? = state.withLockUnchecked { storage in
            let dropCount = min(storage.samples.count, max(0, absoluteOffset - storage.baseSampleOffset))
            guard dropCount > 0 else {
                return nil
            }
            let remainingCount = storage.samples.count - dropCount
            if remainingCount > 0 {
                replacement.append(contentsOf: storage.samples[dropCount...])
            }
            let oldBuffer = storage.samples
            storage.samples = replacement
            storage.baseSampleOffset += dropCount
            return oldBuffer
        }
        if var oldBuffer = discarded {
            SecureMemory.zero(&oldBuffer)
        }
    }

    func drain() -> [Float] {
        state.withLock { storage in
            let copy = storage.samples
            SecureMemory.zero(&storage.samples)
            storage.baseSampleOffset = 0
            return copy
        }
    }

    func discard() {
        state.withLock { storage in
            SecureMemory.zero(&storage.samples)
            storage.baseSampleOffset = 0
        }
    }
}

/// Passes the peak meter sample across each poll window from the CoreAudio render thread to a
/// Swift polling task without spawning Swift tasks on the real-time audio thread.
private final class LatestMeterBuffer: Sendable {
    private let state = OSAllocatedUnfairLock<AudioMeterSample?>(initialState: nil)

    func update(_ sample: AudioMeterSample) {
        state.withLock { current in
            if let existing = current {
                current = existing.peakCombined(with: sample)
            } else {
                current = sample
            }
        }
    }

    func take() -> AudioMeterSample? {
        state.withLock { current in
            let value = current
            current = nil
            return value
        }
    }
}

/// Owns preallocated buffers and resampler used exclusively on CoreAudio's serialized input render thread
/// between `AudioOutputUnitStart` and `AudioOutputUnitStop`.
private final class AudioRenderContext {
    let audioUnit: AudioComponentInstance
    let converter: AVAudioConverter
    let renderBuffer: AVAudioPCMBuffer
    let monoDownmixBuffer: AVAudioPCMBuffer?
    let outputBuffer: AVAudioPCMBuffer
    let channelCount: Int
    let accumulator: SampleAccumulator
    let latestMeter: LatestMeterBuffer
    var spectrumAnalyzer = VoiceSpectrumAnalyzer()
    // Stores the single source buffer for `AVAudioConverterInputBlock` so `@Sendable` SDK annotations compile cleanly.
    let pendingInput = OSAllocatedUnfairLock<AVAudioPCMBuffer?>(uncheckedState: nil)

    init(
        audioUnit: AudioComponentInstance,
        converter: AVAudioConverter,
        renderBuffer: AVAudioPCMBuffer,
        monoDownmixBuffer: AVAudioPCMBuffer?,
        outputBuffer: AVAudioPCMBuffer,
        channelCount: Int,
        accumulator: SampleAccumulator,
        latestMeter: LatestMeterBuffer
    ) {
        self.audioUnit = audioUnit
        self.converter = converter
        self.renderBuffer = renderBuffer
        self.monoDownmixBuffer = monoDownmixBuffer
        self.outputBuffer = outputBuffer
        self.channelCount = channelCount
        self.accumulator = accumulator
        self.latestMeter = latestMeter
    }

    func processInput(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timeStamp: UnsafePointer<AudioTimeStamp>,
        frameCount: UInt32
    ) -> OSStatus {
        guard frameCount > 0, frameCount <= renderBuffer.frameCapacity else {
            return noErr
        }

        renderBuffer.frameLength = frameCount
        let byteSize = frameCount * UInt32(MemoryLayout<Float>.size)
        let mutableList = UnsafeMutableAudioBufferListPointer(renderBuffer.mutableAudioBufferList)
        for index in 0..<mutableList.count {
            mutableList[index].mDataByteSize = byteSize
        }

        let renderStatus = AudioUnitRender(
            audioUnit,
            actionFlags,
            timeStamp,
            1,
            frameCount,
            renderBuffer.mutableAudioBufferList
        )
        guard renderStatus == noErr else {
            return renderStatus
        }

        let sourceBuffer: AVAudioPCMBuffer
        if let monoBuffer = monoDownmixBuffer,
            let sourceChannels = renderBuffer.floatChannelData,
            let destChannel = monoBuffer.floatChannelData?[0]
        {
            let frames = Int(frameCount)
            let count = max(channelCount, 1)
            let scale = 1.0 / Float(count)
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<count {
                    sum += sourceChannels[channel][frame]
                }
                destChannel[frame] = sum * scale
            }
            monoBuffer.frameLength = frameCount
            sourceBuffer = monoBuffer
        } else {
            sourceBuffer = renderBuffer
        }

        outputBuffer.frameLength = 0
        var conversionError: NSError?
        let inputLock = pendingInput
        inputLock.withLockUnchecked { $0 = sourceBuffer }
        defer { inputLock.withLockUnchecked { $0 = nil } }
        let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            let nextBuffer = inputLock.withLockUnchecked { stored -> AVAudioPCMBuffer? in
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
            return noErr
        }

        let convertedCount = Int(outputBuffer.frameLength)
        guard convertedCount > 0, let channelData = outputBuffer.floatChannelData?[0] else {
            return noErr
        }

        let pointer = UnsafeBufferPointer(start: channelData, count: convertedCount)
        accumulator.append(pointer)

        let sample = spectrumAnalyzer.analyze(pointer)
        latestMeter.update(sample)
        return noErr
    }
}

private func auhalInputRenderCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    _ = inBusNumber
    _ = ioData
    let context = Unmanaged<AudioRenderContext>.fromOpaque(inRefCon).takeUnretainedValue()
    return context.processInput(
        actionFlags: ioActionFlags,
        timeStamp: inTimeStamp,
        frameCount: inNumberFrames
    )
}

private final class AudioCaptureSession {
    private static let levelPollInterval: Duration = .milliseconds(50)

    private let audioUnit: AudioComponentInstance
    private let context: AudioRenderContext
    private let levelPollTask: Task<Void, Never>
    private var isStopped = false

    init(
        audioUnit: AudioComponentInstance,
        context: AudioRenderContext,
        onMeter: @escaping @Sendable (AudioMeterSample) -> Void
    ) {
        self.audioUnit = audioUnit
        self.context = context
        self.levelPollTask = Self.makeMeterPollTask(meterBuffer: context.latestMeter, onMeter: onMeter)
    }

    private static func makeMeterPollTask(
        meterBuffer: LatestMeterBuffer,
        onMeter: @escaping @Sendable (AudioMeterSample) -> Void
    ) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                if let sample = meterBuffer.take() {
                    onMeter(sample)
                }
                try? await Task.sleep(for: levelPollInterval)
            }
        }
    }

    var accumulator: SampleAccumulator {
        context.accumulator
    }

    func stop() {
        guard !isStopped else {
            return
        }
        isStopped = true
        levelPollTask.cancel()
        // Stop and dispose the AUHAL before context can deallocate so the render callback cannot fire again.
        AudioOutputUnitStop(audioUnit)
        AudioUnitUninitialize(audioUnit)
        AudioComponentInstanceDispose(audioUnit)
    }

    deinit {
        stop()
    }
}

/// Captures microphone audio through an input-only CoreAudio AUHAL unit so macOS never creates
/// an output-coupled aggregate device (such as AirPlay + USB mic) that delays capture startup.
public actor AVAudioCaptureService: AudioCapturing {
    private static let targetSampleRate: Double = 16_000
    private var activeSession: AudioCaptureSession?

    public init() {}

    public func availableInputDevices() async -> [AudioInputDevice] {
        Self.enumerateInputDevices()
    }

    public func startCapture(
        deviceUID: String?,
        onMeter: @escaping @Sendable (AudioMeterSample) -> Void
    ) async throws {
        if let existing = activeSession {
            existing.stop()
            existing.accumulator.discard()
            activeSession = nil
        }

        let deviceID = Self.resolveInputDeviceID(preferredUID: deviceUID)
        guard deviceID != 0 else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var componentDescription = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &componentDescription) else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var maybeUnit: AudioComponentInstance?
        guard AudioComponentInstanceNew(component, &maybeUnit) == noErr, let audioUnit = maybeUnit else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var initialized = false
        var renderContext: AudioRenderContext?
        do {
            let (renderFormat, bufferCapacity) = try Self.configureAudioUnit(audioUnit, deviceID: deviceID)
            let context = try Self.makeRenderContext(
                audioUnit: audioUnit,
                renderFormat: renderFormat,
                bufferCapacity: bufferCapacity
            )
            renderContext = context

            var callbackStruct = AURenderCallbackStruct(
                inputProc: auhalInputRenderCallback,
                inputProcRefCon: Unmanaged.passUnretained(context).toOpaque()
            )
            let callbackStatus = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_SetInputCallback,
                kAudioUnitScope_Global,
                0,
                &callbackStruct,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            )
            guard callbackStatus == noErr else {
                throw AudioCaptureError.audioUnitUnavailable
            }

            guard AudioUnitInitialize(audioUnit) == noErr else {
                throw AudioCaptureError.audioUnitUnavailable
            }
            initialized = true

            guard AudioOutputUnitStart(audioUnit) == noErr else {
                throw AudioCaptureError.audioUnitUnavailable
            }

            activeSession = AudioCaptureSession(audioUnit: audioUnit, context: context, onMeter: onMeter)
        } catch {
            // Keep renderContext alive until after the audio unit is uninitialized and disposed.
            withExtendedLifetime(renderContext) {
                if initialized {
                    AudioUnitUninitialize(audioUnit)
                }
                AudioComponentInstanceDispose(audioUnit)
            }
            throw error
        }
    }

    private static func configureAudioUnit(
        _ audioUnit: AudioComponentInstance,
        deviceID: AudioDeviceID
    ) throws -> (renderFormat: AVAudioFormat, bufferCapacity: AVAudioFrameCount) {
        var enableInput: UInt32 = 1
        let inputStatus = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &enableInput,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard inputStatus == noErr else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var disableOutput: UInt32 = 0
        let outputStatus = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &disableOutput,
            UInt32(MemoryLayout<UInt32>.size)
        )
        guard outputStatus == noErr else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var mutableDeviceID = deviceID
        let bindStatus = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard bindStatus == noErr else {
            throw AudioCaptureError.audioUnitUnavailable
        }

        var hardwareASBD = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let formatQueryStatus = AudioUnitGetProperty(
            audioUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            1,
            &hardwareASBD,
            &asbdSize
        )
        guard formatQueryStatus == noErr, hardwareASBD.mSampleRate > 0, hardwareASBD.mChannelsPerFrame > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }

        let hardwareChannels = AVAudioChannelCount(hardwareASBD.mChannelsPerFrame)
        guard
            let renderFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: hardwareASBD.mSampleRate,
                channels: hardwareChannels,
                interleaved: false
            )
        else {
            throw AudioCaptureError.invalidInputFormat
        }

        var clientASBD = renderFormat.streamDescription.pointee
        let setFormatStatus = AudioUnitSetProperty(
            audioUnit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            1,
            &clientASBD,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        )
        guard setFormatStatus == noErr else {
            throw AudioCaptureError.invalidInputFormat
        }

        var maxFramesPerSlice: UInt32 = 4_096
        var maxFramesSize = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioUnitGetProperty(
            audioUnit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &maxFramesPerSlice,
            &maxFramesSize
        )
        return (renderFormat, AVAudioFrameCount(max(maxFramesPerSlice, 4_096)))
    }

    private static func makeRenderContext(
        audioUnit: AudioComponentInstance,
        renderFormat: AVAudioFormat,
        bufferCapacity: AVAudioFrameCount
    ) throws -> AudioRenderContext {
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

        // AVAudioConverter handles 1- and 2-channel sources directly; downmix >2-channel interfaces first.
        let hardwareChannels = renderFormat.channelCount
        let converterInputFormat: AVAudioFormat
        let monoDownmixBuffer: AVAudioPCMBuffer?
        if hardwareChannels > 2 {
            guard
                let monoNativeFormat = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: renderFormat.sampleRate,
                    channels: 1,
                    interleaved: false
                ),
                let downmix = AVAudioPCMBuffer(pcmFormat: monoNativeFormat, frameCapacity: bufferCapacity)
            else {
                throw AudioCaptureError.converterCreationFailed
            }
            converterInputFormat = monoNativeFormat
            monoDownmixBuffer = downmix
        } else {
            converterInputFormat = renderFormat
            monoDownmixBuffer = nil
        }

        guard let converter = AVAudioConverter(from: converterInputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterCreationFailed
        }
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        converter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue

        let ratio = Self.targetSampleRate / renderFormat.sampleRate
        let outputCapacity = max(AVAudioFrameCount(Double(bufferCapacity) * ratio) + 256, 1_024)
        guard
            let renderBuffer = AVAudioPCMBuffer(pcmFormat: renderFormat, frameCapacity: bufferCapacity),
            let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputCapacity)
        else {
            throw AudioCaptureError.converterCreationFailed
        }

        return AudioRenderContext(
            audioUnit: audioUnit,
            converter: converter,
            renderBuffer: renderBuffer,
            monoDownmixBuffer: monoDownmixBuffer,
            outputBuffer: outputBuffer,
            channelCount: Int(hardwareChannels),
            accumulator: SampleAccumulator(),
            latestMeter: LatestMeterBuffer()
        )
    }

    public func bufferedSampleCount() async -> Int {
        activeSession?.accumulator.bufferedCount() ?? 0
    }

    public func snapshotSamples() async -> AudioCaptureSnapshot {
        activeSession?.accumulator.snapshot() ?? AudioCaptureSnapshot(baseSampleOffset: 0, samples: [])
    }

    public func trimCapturedSamples(throughAbsoluteOffset absoluteOffset: Int) async {
        activeSession?.accumulator.trim(throughAbsoluteOffset: absoluteOffset)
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

    private static func resolveInputDeviceID(preferredUID: String?) -> AudioDeviceID {
        if let preferredUID, !preferredUID.isEmpty, let matched = audioDeviceID(forUID: preferredUID) {
            return matched
        }
        return defaultInputDeviceID()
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
