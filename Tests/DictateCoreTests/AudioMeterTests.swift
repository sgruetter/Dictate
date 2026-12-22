import DictateCore
import Foundation
import Testing

@Suite("AudioMeter")
struct AudioMeterTests {
    private static func sineWave(frequency: Float, amplitude: Float, count: Int, sampleRate: Float = 16_000) -> [Float]
    {
        (0..<count).map { index in
            amplitude * sin(2.0 * Float.pi * frequency * Float(index) / sampleRate)
        }
    }

    @Test("VoiceSpectrumAnalyzer isolates low vowels, mid formants, and high fricatives while rejecting DC and hum")
    func spectrumAnalyzerSeparatesSpeechBands() {
        var lowAnalyzer = VoiceSpectrumAnalyzer()
        let lowSample = lowAnalyzer.analyze(Self.sineWave(frequency: 190, amplitude: 0.05, count: 512))
        #expect(lowSample.bands.b0 > 0.35)
        #expect(lowSample.bands.b0 > lowSample.bands.b4 * 3)
        #expect(lowSample.bands.b0 > lowSample.bands.b6 * 3)

        var midAnalyzer = VoiceSpectrumAnalyzer()
        let midSample = midAnalyzer.analyze(Self.sineWave(frequency: 1_750, amplitude: 0.05, count: 512))
        #expect(midSample.bands.b4 > 0.45)
        #expect(midSample.bands.b4 > midSample.bands.b0 * 3)
        #expect(midSample.bands.b4 > midSample.bands.b6 * 3)

        var highAnalyzer = VoiceSpectrumAnalyzer()
        let highSample = highAnalyzer.analyze(Self.sineWave(frequency: 4_500, amplitude: 0.05, count: 512))
        #expect(highSample.bands.b6 > 0.45)
        #expect(highSample.bands.b6 > highSample.bands.b0 * 3)
        #expect(highSample.bands.b6 > highSample.bands.b2 * 3)

        var humAnalyzer = VoiceSpectrumAnalyzer()
        let humSample = humAnalyzer.analyze(Self.sineWave(frequency: 50, amplitude: 0.05, count: 512))
        #expect(humSample.bands.b1 < 0.05)
        #expect(humSample.bands.b3 < 0.05)
        #expect(humSample.bands.b6 < 0.05)
    }

    @Test("AudioMeterNormalizer keeps digital silence and steady per-band ambient noise calm")
    func silenceAndSteadyNoiseStayCalm() {
        var normalizer = AudioMeterNormalizer()

        for _ in 0..<10 {
            #expect(normalizer.process(.zero) == .zero)
        }

        normalizer.reset()
        var last = AudioSpectrumBands.zero
        for tick in 0..<50 {
            let jitter: Float = tick.isMultiple(of: 2) ? 0.002 : 0.0
            last = normalizer.process(
                AudioSpectrumBands(
                    0.060 + jitter,
                    0.045 + jitter,
                    0.030 + jitter,
                    0.025 + jitter,
                    0.020 + jitter,
                    0.025 + jitter,
                    0.040 + jitter
                )
            )
        }
        for index in 0..<AudioSpectrumBands.count {
            #expect(last[index] <= 0.05)
        }
    }

    @Test("AudioMeterNormalizer preserves headroom on steady speech while keeping soft, normal, and loud nuance")
    func headroomAndNuancedDynamics() {
        var normalizer = AudioMeterNormalizer()
        let roomNoise = AudioSpectrumBands(0.03, 0.025, 0.02, 0.02, 0.015, 0.015, 0.02)
        for _ in 0..<10 {
            _ = normalizer.process(roomNoise)
        }

        // Steady conversational speech with vowel energy centered around bands 1-3.
        let normalSpeech = AudioSpectrumBands(0.14, 0.28, 0.24, 0.16, 0.09, 0.05, 0.04)
        var steady = AudioSpectrumBands.zero
        for _ in 0..<25 {
            steady = normalizer.process(normalSpeech)
        }
        #expect(steady.b1 >= 0.55)
        #expect(steady.b1 <= 0.85)
        #expect(steady.b1 > steady.b4 + 0.30)
        #expect(steady.b5 < 0.20)

        // Quieter speech sits noticeably lower without collapsing to zero.
        let quietSpeech = AudioSpectrumBands(0.08, 0.14, 0.12, 0.09, 0.05, 0.03, 0.03)
        var quiet = AudioSpectrumBands.zero
        for _ in 0..<10 {
            quiet = normalizer.process(quietSpeech)
        }
        #expect(quiet.b1 >= 0.18)
        #expect(quiet.b1 < steady.b1 - 0.15)

        // Sudden louder emphasis genuinely breaks above the normal headroom ceiling.
        let emphasized = AudioSpectrumBands(0.20, 0.55, 0.42, 0.28, 0.16, 0.10, 0.08)
        var peakHit: Float = 0
        for _ in 0..<3 {
            peakHit = max(peakHit, normalizer.process(emphasized).b1)
        }
        #expect(peakHit >= 0.88)
    }

    @Test("AudioMeterNormalizer recovers sensitivity after a loud transient spike and resets cleanly")
    func spikeRecoveryAndReset() {
        var normalizer = AudioMeterNormalizer()
        let noise = AudioSpectrumBands(repeating: 0.02)
        for _ in 0..<5 {
            _ = normalizer.process(noise)
        }

        for _ in 0..<8 {
            _ = normalizer.process(AudioSpectrumBands(repeating: 0.95))
        }

        let quietSpeech = AudioSpectrumBands(0.06, 0.15, 0.13, 0.08, 0.04, 0.03, 0.02)
        // Let the release envelope settle from the spike while runningPeak is still elevated.
        var suppressed: Float = 1
        for _ in 0..<15 {
            suppressed = normalizer.process(quietSpeech).b1
        }
        var afterDecay: Float = 0
        for _ in 0..<220 {
            afterDecay = normalizer.process(quietSpeech).b1
        }
        #expect(suppressed < 0.30)
        #expect(afterDecay > suppressed + 0.25)
        #expect(afterDecay >= 0.55)

        normalizer.reset()
        #expect(normalizer.process(AudioSpectrumBands(repeating: .nan)) == .zero)
        #expect(normalizer.process(AudioSpectrumBands(repeating: 0.01)) == .zero)
    }

    @Test("SpeechAudioGate rejects silence, steady fan hum, and key clicks while accepting quiet and loud speech")
    func speechAudioGateFiltersSilenceAndClicks() {
        // Pure silence and quiet ambient floor.
        #expect(SpeechAudioGate.containsSpeech(Array(repeating: 0, count: 16_000)) == false)
        #expect(SpeechAudioGate.containsSpeech(Self.sineWave(frequency: 120, amplitude: 0.001, count: 16_000)) == false)

        // Steady moderate fan hum without speech modulation.
        let steadyHum = Self.sineWave(frequency: 180, amplitude: 0.012, count: 16_000)
        #expect(SpeechAudioGate.containsSpeech(steadyHum) == false)

        // Two brief 20 ms key-press / key-release clicks surrounded by silence.
        var clicksOnly = Array(repeating: Float(0.0005), count: 16_000)
        for index in 320..<640 {
            clicksOnly[index] = 0.08
        }
        for index in 12_800..<13_120 {
            clicksOnly[index] = 0.08
        }
        #expect(SpeechAudioGate.containsSpeech(clicksOnly) == false)

        // Soft speech burst (~160 ms) on a quiet low-gain microphone.
        var quietSpeech = Array(repeating: Float(0.0004), count: 16_000)
        let burst = Self.sineWave(frequency: 300, amplitude: 0.005, count: 2_560)
        for index in 0..<burst.count {
            quietSpeech[3_200 + index] = burst[index]
        }
        #expect(SpeechAudioGate.containsSpeech(quietSpeech) == true)

        // Speech over steady room hum.
        var noisyRoomSpeech = steadyHum
        let voiceOverHum = Self.sineWave(frequency: 400, amplitude: 0.030, count: 3_200)
        for index in 0..<voiceOverHum.count {
            noisyRoomSpeech[4_000 + index] += voiceOverHum[index]
        }
        #expect(SpeechAudioGate.containsSpeech(noisyRoomSpeech) == true)

        // Continuous loud speech with no quiet frames.
        let loudContinuous = Self.sineWave(frequency: 350, amplitude: 0.08, count: 8_000)
        #expect(SpeechAudioGate.containsSpeech(loudContinuous) == true)
    }

    @Test("SpeechAudioGate rejects low-frequency thumps, typing bursts, varying room noise, broadband breaths, and DC")
    func speechAudioGateRejectsRealWorldNonSpeech() {
        // Minimal repro: 1.5 s silence with one 60 ms 85 Hz desk/key thump that triggers Whisper "Thank you.".
        var singleLowThump = Array(repeating: Float(0), count: 24_000)
        for index in 0..<960 {
            let t = Float(index) / 16_000.0
            let env = exp(-Float(index) / (960.0 * 0.3))
            singleLowThump[6_000 + index] = sin(2.0 * Float.pi * 85.0 * t) * 0.025 * env
        }
        #expect(SpeechAudioGate.containsSpeech(singleLowThump) == false)

        // Loud 500 ms low-frequency desk knock (110 Hz).
        var loudDeskKnock = Array(repeating: Float(0), count: 48_000)
        for index in 0..<8_000 {
            let t = Float(index) / 16_000.0
            let env = exp(-Float(index) / (8_000.0 * 0.3))
            loudDeskKnock[12_000 + index] = sin(2.0 * Float.pi * 110.0 * t) * 0.20 * env
        }
        #expect(SpeechAudioGate.containsSpeech(loudDeskKnock) == false)

        // Deterministic PRNG for noise, clicks, and breath bursts.
        var rngState: UInt64 = 42
        func nextUnitFloat() -> Float {
            rngState = rngState &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let upper = UInt32(truncatingIfNeeded: rngState >> 32)
            return (Float(upper) / Float(UInt32.max)) * 2.0 - 1.0
        }

        // Five mechanical keyboard clicks across 2 s.
        var typingClicks = Array(repeating: Float(0), count: 32_000)
        for clickIndex in 0..<5 {
            let start = 4_000 + clickIndex * 5_000
            for offset in 0..<900 {
                let env = exp(-Float(offset) / (900.0 * 0.28))
                typingClicks[start + offset] = nextUnitFloat() * 0.06 * env
            }
        }
        #expect(SpeechAudioGate.containsSpeech(typingClicks) == false)

        // Loud 400 ms broadband exhale / white-noise burst.
        var broadbandBurst = Array(repeating: Float(0), count: 48_000)
        for offset in 0..<6_400 {
            let phase = Float(offset) / 6_399.0
            broadbandBurst[16_000 + offset] = nextUnitFloat() * 0.05 * sin(Float.pi * phase)
        }
        #expect(SpeechAudioGate.containsSpeech(broadbandBurst) == false)

        // Slowly varying ambient pinkish noise without speech.
        var b0: Float = 0
        var b1: Float = 0
        var b2: Float = 0
        var varyingNoise = Array(repeating: Float(0), count: 48_000)
        for index in 0..<varyingNoise.count {
            let white = nextUnitFloat()
            b0 = 0.99765 * b0 + white * 0.0990460
            b1 = 0.96300 * b1 + white * 0.2965164
            b2 = 0.57000 * b2 + white * 1.0526913
            let mod: Float = 0.4 + 0.8 * sin(2.0 * Float.pi * Float(index) / 16_000.0 * 0.5)
            varyingNoise[index] = (b0 + b1 + b2 + white * 0.1848) * 0.15 * 0.015 * mod
        }
        #expect(SpeechAudioGate.containsSpeech(varyingNoise) == false)

        // Constant DC offset is not speech.
        #expect(SpeechAudioGate.containsSpeech(Array(repeating: Float(0.25), count: 16_000)) == false)
    }
}
