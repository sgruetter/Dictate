import DictateCore
import Testing

@Suite("DictationTextPipeline")
struct DictationTextPipelineTests {
    @Test("Removes English and German fillers while keeping capitalization clean")
    func removesFillersAndRestoresCapitalization() {
        let english = FillerWordFilter.removeFillers(
            from: "Um, I think, uh, we should ship today.",
            languages: ["en"]
        )
        #expect(english == "I think, we should ship today.")

        let german = FillerWordFilter.removeFillers(
            from: "Ähm, wir starten heute.",
            languages: ["de"]
        )
        #expect(german == "Wir starten heute.")
    }

    @Test("Auto-detect preserves German and Portuguese words 'er' and 'um' while stripping unambiguous fillers")
    func autoDetectPreservesRealMultilingualWords() {
        let german = FillerWordFilter.removeFillers(
            from: "Ähm, er kommt um 10 Uhr.",
            languages: nil
        )
        #expect(german == "Er kommt um 10 Uhr.")

        let portuguese = FillerWordFilter.removeFillers(
            from: "Uh, um cafe por favor.",
            languages: nil
        )
        #expect(portuguese == "Um cafe por favor.")
    }

    @Test("Preserves newlines and cleans orphaned sentence punctuation")
    func preservesNewlinesAndCleansOrphanedPunctuation() {
        let multiline = FillerWordFilter.removeFillers(
            from: "Line one.\nUh, line two.",
            languages: ["en"]
        )
        #expect(multiline == "Line one.\nLine two.")

        let orphanedPeriod = FillerWordFilter.removeFillers(
            from: "Hello. Um.",
            languages: ["en"]
        )
        #expect(orphanedPeriod == "Hello.")
    }

    @Test("Does not strip filler substrings inside normal words")
    func preservesSubstringsInsideNormalWords() {
        let output = FillerWordFilter.removeFillers(
            from: "Umbrella and summer forums work properly.",
            languages: ["en"]
        )
        #expect(output == "Umbrella and summer forums work properly.")
    }

    @Test("Applies custom vocabulary after filler removal so lowercase terms stay lowercase")
    func vocabularyRunsAfterFillerRemoval() throws {
        let englishModel = try #require(SpeechModelCatalog.model(for: "parakeet-tdt-v2"))
        let settings = DictationSettings(
            selectedModelID: englishModel.id,
            removeFillerWords: true,
            vocabulary: [
                VocabularyEntry(spoken: "pnpm", replacement: "pnpm"),
                VocabularyEntry(spoken: "swift pm", replacement: "SwiftPM"),
            ]
        )

        let result = DictationTextPipeline.process(
            "Um, pnpm works alongside swift pm.",
            model: englishModel,
            settings: settings
        )
        #expect(result == "pnpm works alongside SwiftPM.")
    }

    @Test("Respects disabled filler removal while still applying vocabulary")
    func respectsDisabledFillerRemoval() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings(
            removeFillerWords: false,
            vocabulary: [VocabularyEntry(spoken: "dictate", replacement: "Dictate")]
        )

        let result = DictationTextPipeline.process("Uh, dictate works.", model: model, settings: settings)
        #expect(result == "Uh, Dictate works.")
    }

    @Test("Single-pass vocabulary replacement prevents chained double rewrites")
    func singlePassPreventsChainedRewrites() {
        let entries = [
            VocabularyEntry(spoken: "next js", replacement: "Next.js"),
            VocabularyEntry(spoken: "js", replacement: "JavaScript"),
            VocabularyEntry(spoken: "swift ui", replacement: "SwiftUI"),
            VocabularyEntry(spoken: "swift", replacement: "Swift"),
        ]

        let result = VocabularyReplacer.apply(entries, to: "Use next js with js and swift ui in swift.")
        #expect(result == "Use Next.js with JavaScript and SwiftUI in Swift.")
    }
}
