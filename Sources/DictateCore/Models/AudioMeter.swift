import Foundation

/// Fixed-size inline container for seven speech frequency bands so real-time audio callbacks
/// never allocate on the heap.
public struct AudioSpectrumBands: Equatable, Sendable {
    public static let count = 7
    public static let zero = AudioSpectrumBands(0, 0, 0, 0, 0, 0, 0)

    public var b0: Float
    public var b1: Float
    public var b2: Float
    public var b3: Float
    public var b4: Float
    public var b5: Float
    public var b6: Float

    public init(
        _ b0: Float,
        _ b1: Float,
        _ b2: Float,
        _ b3: Float,
        _ b4: Float,
        _ b5: Float,
        _ b6: Float
    ) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.b3 = b3
        self.b4 = b4
        self.b5 = b5
        self.b6 = b6
    }

    public init(repeating value: Float) {
        self.init(value, value, value, value, value, value, value)
    }

    public subscript(index: Int) -> Float {
        get {
            switch index {
            case 0:
                return b0
            case 1:
                return b1
            case 2:
                return b2
            case 3:
                return b3
            case 4:
                return b4
            case 5:
                return b5
            case 6:
                return b6
            default:
                return 0
            }
        }
        set {
            switch index {
            case 0:
                b0 = newValue
            case 1:
                b1 = newValue
            case 2:
                b2 = newValue
            case 3:
                b3 = newValue
            case 4:
                b4 = newValue
            case 5:
                b5 = newValue
            case 6:
                b6 = newValue
            default:
                break
            }
        }
    }

    public func maxElementwise(with other: AudioSpectrumBands) -> AudioSpectrumBands {
        AudioSpectrumBands(
            max(b0, other.b0),
            max(b1, other.b1),
            max(b2, other.b2),
            max(b3, other.b3),
            max(b4, other.b4),
            max(b5, other.b5),
            max(b6, other.b6)
        )
    }
}

public struct AudioMeterSample: Equatable, Sendable {
    public static let zero = AudioMeterSample(level: 0, bands: .zero)

    /// Broadband RMS-derived level (`0...1`) used for silence auto-stop detection.
    public let level: Float
    /// Seven contiguous speech-band magnitudes (`0...1`, ~125 Hz to 6 kHz) for visual metering.
    public let bands: AudioSpectrumBands

    public init(level: Float, bands: AudioSpectrumBands) {
        self.level = level
        self.bands = bands
    }

    public init(uniformLevel level: Float) {
        let clamped = min(max(level, 0), 1)
        self.level = clamped
        self.bands = AudioSpectrumBands(repeating: clamped)
    }

    public func peakCombined(with other: AudioMeterSample) -> AudioMeterSample {
        AudioMeterSample(
            level: max(level, other.level),
            bands: bands.maxElementwise(with: other.bands)
        )
    }
}

/// Real-time-safe 256-point FFT voice spectrum analyzer for 16 kHz mono PCM streams.
/// Preallocates all scratch buffers in `init()` so `analyze(_:)` performs zero heap allocations.
public struct VoiceSpectrumAnalyzer: Sendable {
    private static let fftSize = 256
    private static let hopSize = 128

    // Contiguous 62.5 Hz FFT bin ranges spanning ~125 Hz to 6 kHz, skipping DC and sub-100 Hz rumble.
    private static let bandBinStarts: [Int] = [2, 5, 9, 15, 23, 35, 55]
    private static let bandBinEnds: [Int] = [4, 8, 14, 22, 34, 54, 96]
    // Mild high-frequency tilt for integrated Bark-like bands so upper formants and consonants stay clear beside bass.
    private static let bandTiltGains: [Float] = [0.75, 0.90, 1.00, 1.15, 1.30, 1.45, 1.60]

    private let hannWindow: [Float]
    private let bitReversedIndices: [Int]
    private let twiddleCos: [Float]
    private let twiddleSin: [Float]

    private var ringBuffer: [Float]
    private var realScratch: [Float]
    private var imagScratch: [Float]
    private var writeIndex = 0
    private var filledSamples = 0
    private var samplesSinceHop = 0
    private var latestBands: AudioSpectrumBands = .zero

    public init() {
        let size = Self.fftSize
        var window = Array(repeating: Float(0), count: size)
        let denom = Float(size - 1)
        for index in 0..<size {
            window[index] = 0.5 * (1.0 - cos(2.0 * Float.pi * Float(index) / denom))
        }
        self.hannWindow = window

        let bitCount = 8
        var reversed = Array(repeating: 0, count: size)
        for index in 0..<size {
            var value = index
            var output = 0
            for _ in 0..<bitCount {
                output = (output << 1) | (value & 1)
                value >>= 1
            }
            reversed[index] = output
        }
        self.bitReversedIndices = reversed

        let halfSize = size / 2
        var cosTable = Array(repeating: Float(0), count: halfSize)
        var sinTable = Array(repeating: Float(0), count: halfSize)
        for index in 0..<halfSize {
            let angle = -2.0 * Float.pi * Float(index) / Float(size)
            cosTable[index] = cos(angle)
            sinTable[index] = sin(angle)
        }
        self.twiddleCos = cosTable
        self.twiddleSin = sinTable

        self.ringBuffer = Array(repeating: 0, count: size)
        self.realScratch = Array(repeating: 0, count: size)
        self.imagScratch = Array(repeating: 0, count: size)
    }

    public mutating func analyze(_ samples: UnsafeBufferPointer<Float>) -> AudioMeterSample {
        guard !samples.isEmpty else {
            return AudioMeterSample(level: 0, bands: latestBands)
        }

        let size = Self.fftSize
        let mask = size - 1
        var sumSquares: Float = 0
        var peakBands = AudioSpectrumBands.zero
        var computedSpectrum = false

        for sample in samples {
            sumSquares += sample * sample
            ringBuffer[writeIndex] = sample
            writeIndex = (writeIndex + 1) & mask
            if filledSamples < size {
                filledSamples += 1
            }
            samplesSinceHop += 1
            if filledSamples == size, samplesSinceHop >= Self.hopSize {
                samplesSinceHop = 0
                let bands = computeSpectrumBands()
                latestBands = bands
                peakBands = computedSpectrum ? peakBands.maxElementwise(with: bands) : bands
                computedSpectrum = true
            }
        }

        let rms = sqrt(sumSquares / Float(samples.count))
        let rawLevel = min(max(sqrt(rms) * 2.5, 0), 1)
        let outputBands = computedSpectrum ? peakBands : latestBands
        return AudioMeterSample(level: rawLevel, bands: outputBands)
    }

    public mutating func analyze(_ samples: [Float]) -> AudioMeterSample {
        samples.withUnsafeBufferPointer { pointer in
            analyze(pointer)
        }
    }

    private mutating func computeSpectrumBands() -> AudioSpectrumBands {
        let size = Self.fftSize
        let mask = size - 1

        for index in 0..<size {
            let sampleIndex = (writeIndex + index) & mask
            let dest = bitReversedIndices[index]
            realScratch[dest] = ringBuffer[sampleIndex] * hannWindow[index]
            imagScratch[dest] = 0
        }

        var step = 2
        while step <= size {
            let halfStep = step >> 1
            let twiddleStride = size / step
            var blockStart = 0
            while blockStart < size {
                var twiddleIndex = 0
                for offset in 0..<halfStep {
                    let cosVal = twiddleCos[twiddleIndex]
                    let sinVal = twiddleSin[twiddleIndex]
                    let evenIndex = blockStart + offset
                    let oddIndex = evenIndex + halfStep

                    let oddReal = realScratch[oddIndex]
                    let oddImag = imagScratch[oddIndex]
                    let tReal = cosVal * oddReal - sinVal * oddImag
                    let tImag = sinVal * oddReal + cosVal * oddImag

                    let evenReal = realScratch[evenIndex]
                    let evenImag = imagScratch[evenIndex]
                    realScratch[evenIndex] = evenReal + tReal
                    imagScratch[evenIndex] = evenImag + tImag
                    realScratch[oddIndex] = evenReal - tReal
                    imagScratch[oddIndex] = evenImag - tImag

                    twiddleIndex += twiddleStride
                }
                blockStart += step
            }
            step <<= 1
        }

        // Integrated Hann-windowed single-sided energy factor: 1 / (N * sqrt(3/32)) ≈ 3.266 / N.
        let normalization = 3.266 / Float(size)
        var bands = AudioSpectrumBands.zero
        for bandIndex in 0..<AudioSpectrumBands.count {
            let startBin = Self.bandBinStarts[bandIndex]
            let endBin = Self.bandBinEnds[bandIndex]
            var powerSum: Float = 0
            for bin in startBin...endBin {
                let re = realScratch[bin]
                let im = imagScratch[bin]
                powerSum += re * re + im * im
            }
            let bandAmplitude = sqrt(powerSum) * normalization * Self.bandTiltGains[bandIndex]
            bands[bandIndex] = min(max(sqrt(bandAmplitude) * 2.2, 0), 1)
        }
        return bands
    }
}

/// Normalizes seven speech frequency bands into nuanced `0...1` visual levels using per-band
/// ambient noise-floor tracking and a shared peak envelope with headroom.
public struct AudioMeterNormalizer: Sendable {
    private static let initialNoiseFloorCap: Float = 0.045
    private static let maxNoiseFloor: Float = 0.16
    private static let noiseAdaptationBand: Float = 0.05
    private static let noiseFloorAlphaDown: Float = 0.30
    private static let noiseFloorAlphaUp: Float = 0.04
    private static let gateMargin: Float = 0.012
    private static let minimumPeakSpan: Float = 0.09
    private static let peakAttackAlpha: Float = 0.25
    private static let peakDecayFactor: Float = 0.992
    private static let headroomFactor: Float = 1.25
    private static let responseExponent: Float = 0.90
    private static let attackAlpha: Float = 0.65
    private static let releaseAlpha: Float = 0.30

    private var noiseFloors: AudioSpectrumBands?
    private var runningPeak: Float = AudioMeterNormalizer.minimumPeakSpan
    private var smoothedBands: AudioSpectrumBands = .zero

    public init() {}

    public mutating func reset() {
        noiseFloors = nil
        runningPeak = Self.minimumPeakSpan
        smoothedBands = .zero
    }

    public mutating func process(_ rawBands: AudioSpectrumBands) -> AudioSpectrumBands {
        var floors = noiseFloors ?? .zero
        var aboveFloors = AudioSpectrumBands.zero
        var framePeak: Float = 0

        for index in 0..<AudioSpectrumBands.count {
            let raw = rawBands[index]
            let sample = raw.isFinite ? min(max(raw, 0), 1) : 0

            let currentFloor: Float
            if noiseFloors != nil {
                let existing = floors[index]
                if sample < existing {
                    currentFloor = existing + (sample - existing) * Self.noiseFloorAlphaDown
                } else if sample <= existing + Self.noiseAdaptationBand {
                    let adapted = existing + (sample - existing) * Self.noiseFloorAlphaUp
                    currentFloor = min(adapted, Self.maxNoiseFloor)
                } else {
                    currentFloor = existing
                }
            } else {
                currentFloor = min(sample, Self.initialNoiseFloorCap)
            }
            floors[index] = currentFloor

            let above = max(0, sample - currentFloor - Self.gateMargin)
            aboveFloors[index] = above
            if above > framePeak {
                framePeak = above
            }
        }
        noiseFloors = floors

        if framePeak > runningPeak {
            runningPeak += (framePeak - runningPeak) * Self.peakAttackAlpha
        } else {
            runningPeak = max(Self.minimumPeakSpan, runningPeak * Self.peakDecayFactor)
        }

        let referenceCeiling = max(Self.minimumPeakSpan, runningPeak) * Self.headroomFactor
        for index in 0..<AudioSpectrumBands.count {
            let ratio = min(max(aboveFloors[index] / referenceCeiling, 0), 1)
            let target = ratio > 0 ? pow(ratio, Self.responseExponent) : 0
            let previous = smoothedBands[index]
            let alpha = target >= previous ? Self.attackAlpha : Self.releaseAlpha
            var updated = previous + (target - previous) * alpha
            if updated < 0.005, target == 0 {
                updated = 0
            }
            smoothedBands[index] = min(max(updated, 0), 1)
        }

        return smoothedBands
    }
}

/// Filters out silent recordings, low-frequency desk/key thumps, keyboard clicks, steady hum,
/// and broadband noise bursts using vocal-formant band continuity before transcription so speech
/// models do not hallucinate on non-speech audio.
public enum SpeechAudioGate {
    public static let sampleRate: Double = 16_000
    // 20 ms frames at 16 kHz mono PCM.
    private static let frameSize = 320
    private static let minimumContiguousActiveFrames = 5
    private static let minimumVoicedFramesInRun = 2
    private static let minimumAbsoluteBandLevel: Float = 0.11
    private static let minimumDeltaOverFloor: Float = 0.06
    private static let loudBypassBandLevel: Float = 0.30
    private static let minimumVoicedRatio: Float = 1.4

    public struct Analysis: Sendable {
        fileprivate let vocalLevels: [Float]
        fileprivate let voicedRatios: [Float]
        fileprivate let activeThreshold: Float
        fileprivate let sampleRate: Double

        public var containsSpeech: Bool {
            containsSpeech(frameRange: 0..<vocalLevels.count)
        }

        public func containsSpeech(
            startTime: Double,
            endTime: Double,
            paddingSeconds: Double = 0.25
        ) -> Bool {
            guard !vocalLevels.isEmpty, endTime > startTime else {
                return false
            }
            let frameDuration = Double(SpeechAudioGate.frameSize) / sampleRate
            let paddedStart = max(0, startTime - paddingSeconds)
            let paddedEnd = max(paddedStart, endTime + paddingSeconds)
            let startFrame = max(0, min(vocalLevels.count, Int(floor(paddedStart / frameDuration))))
            let endFrame = max(startFrame, min(vocalLevels.count, Int(ceil(paddedEnd / frameDuration))))
            return containsSpeech(frameRange: startFrame..<endFrame)
        }

        private func containsSpeech(frameRange: Range<Int>) -> Bool {
            let count = frameRange.count
            guard count >= SpeechAudioGate.minimumContiguousActiveFrames else {
                return false
            }
            var runLength = 0
            var voicedInRun = 0
            for index in frameRange {
                if vocalLevels[index] >= activeThreshold {
                    runLength += 1
                    if voicedRatios[index] >= SpeechAudioGate.minimumVoicedRatio {
                        voicedInRun += 1
                    }
                    if runLength >= SpeechAudioGate.minimumContiguousActiveFrames,
                        voicedInRun >= SpeechAudioGate.minimumVoicedFramesInRun
                    {
                        return true
                    }
                } else {
                    runLength = 0
                    voicedInRun = 0
                }
            }
            return false
        }
    }

    public static func analyze(_ samples: [Float], sampleRate: Double = SpeechAudioGate.sampleRate) -> Analysis {
        let frameCount = samples.count / frameSize
        guard frameCount > 0 else {
            return Analysis(
                vocalLevels: [],
                voicedRatios: [],
                activeThreshold: minimumAbsoluteBandLevel,
                sampleRate: sampleRate
            )
        }

        var analyzer = VoiceSpectrumAnalyzer()
        var frameScratch = Array(repeating: Float(0), count: frameSize)
        var vocalLevels: [Float] = []
        var voicedRatios: [Float] = []
        vocalLevels.reserveCapacity(frameCount)
        voicedRatios.reserveCapacity(frameCount)

        for frameIndex in 0..<frameCount {
            let start = frameIndex * frameSize
            for offset in 0..<frameSize {
                let sample = samples[start + offset]
                frameScratch[offset] = sample.isFinite ? sample : 0
            }
            let bands = analyzer.analyze(frameScratch).bands
            // Vocal formant bands b1..b4 (~300 Hz to 2.2 kHz) exclude DC, mains hum, and low thumps.
            let vocal = max(bands.b1, max(bands.b2, max(bands.b3, bands.b4)))
            let high = max(bands.b5, bands.b6)
            vocalLevels.append(vocal)
            voicedRatios.append(vocal / max(0.001, high))
        }

        let sorted = vocalLevels.sorted()
        let floorIndex = min(sorted.count - 1, max(0, (sorted.count - 1) / 5))
        let ambientFloor = sorted[floorIndex]
        let dynamicThreshold = max(minimumAbsoluteBandLevel, ambientFloor + minimumDeltaOverFloor)
        let activeThreshold = min(loudBypassBandLevel, dynamicThreshold)

        return Analysis(
            vocalLevels: vocalLevels,
            voicedRatios: voicedRatios,
            activeThreshold: activeThreshold,
            sampleRate: sampleRate
        )
    }

    public static func containsSpeech(_ samples: [Float]) -> Bool {
        analyze(samples).containsSpeech
    }
}
