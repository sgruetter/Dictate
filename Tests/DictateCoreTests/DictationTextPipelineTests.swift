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

    @Test("Plain vocabulary terms restore exact casing without requiring a spoken phrase")
    func plainVocabularyTermsRestoreExactCasing() {
        let entries = [
            VocabularyEntry(replacement: "PostgreSQL"),
            VocabularyEntry(replacement: "AGENTS.md"),
            VocabularyEntry(spoken: "graph cue el", replacement: "GraphQL"),
        ]

        let result = VocabularyReplacer.apply(
            entries,
            to: "Update agents.md for postgresql and graph cue el or graphql."
        )
        #expect(result == "Update AGENTS.md for PostgreSQL and GraphQL or GraphQL.")
    }

    @Test("Insertion text appends a single trailing space only when enabled and needed")
    func insertionTextAppendsTrailingSpaceWhenEnabled() {
        let enabled = DictationSettings(appendTrailingSpace: true)
        let disabled = DictationSettings(appendTrailingSpace: false)

        #expect(DictationTextPipeline.insertionText("First sentence.", settings: enabled) == "First sentence. ")
        #expect(DictationTextPipeline.insertionText("First sentence.", settings: disabled) == "First sentence.")
        #expect(DictationTextPipeline.insertionText("", settings: enabled).isEmpty)
        #expect(DictationTextPipeline.insertionText("Already spaced ", settings: enabled) == "Already spaced ")
        #expect(DictationTextPipeline.insertionText("Ends with newline\n", settings: enabled) == "Ends with newline\n")
    }

    @Test("Vocabulary match check requires exact spelling and whole-term boundaries")
    func vocabularyMatchedTermsUsesExactSpellingAndBoundaries() {
        let entries = [
            VocabularyEntry(replacement: "Go"),
            VocabularyEntry(replacement: "PostgreSQL"),
            VocabularyEntry(replacement: "AGENTS.md"),
            VocabularyEntry(replacement: "SwiftPM"),
        ]

        let matches = VocabularyReplacer.matchedTerms(
            entries,
            in: "Good morning: update AGENTS.md and postgresql with SwiftPM."
        )
        #expect(matches == ["AGENTS.md", "SwiftPM"])
        #expect(VocabularyReplacer.matchedTerms(entries, in: "").isEmpty)
        #expect(VocabularyReplacer.matchedTerms([], in: "SwiftPM").isEmpty)
    }

    @Test("Auto-punctuation closes unterminated sentences while preserving standalone words and vocabulary terms")
    func autoPunctuationClosesSentencesAndPreservesSingleTerms() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings(
            vocabulary: [
                VocabularyEntry(replacement: "AGENTS.md"),
                VocabularyEntry(replacement: "Spring Boot"),
            ]
        )

        #expect(
            DictationTextPipeline.process("This is great, it works", model: model, settings: settings)
                == "This is great, it works."
        )
        #expect(
            DictationTextPipeline.process("agents.md", model: model, settings: settings)
                == "AGENTS.md"
        )
        #expect(
            DictationTextPipeline.process("spring boot", model: model, settings: settings)
                == "Spring Boot"
        )
        #expect(
            DictationTextPipeline.process("Can we update agents.md", model: model, settings: settings)
                == "Can we update AGENTS.md?"
        )
    }

    @Test("Question detection fixes English and German questions without false positives on declaratives")
    func questionDetectionBalancesRecallAndPrecision() {
        // English true questions (unterminated and period-terminated)
        #expect(SentencePunctuationProcessor.apply(to: "Can we add this.") == "Can we add this?")
        #expect(SentencePunctuationProcessor.apply(to: "Do you know what I mean") == "Do you know what I mean?")
        #expect(SentencePunctuationProcessor.apply(to: "Would this be possible.") == "Would this be possible?")
        #expect(SentencePunctuationProcessor.apply(to: "Is SwiftPM supported") == "Is SwiftPM supported?")
        #expect(
            SentencePunctuationProcessor.apply(to: "What can we do from a model perspective.")
                == "What can we do from a model perspective?")
        #expect(SentencePunctuationProcessor.apply(to: "Which option do you prefer.") == "Which option do you prefer?")
        #expect(SentencePunctuationProcessor.apply(to: "How long does it take") == "How long does it take?")
        #expect(
            SentencePunctuationProcessor.apply(to: "Also, can we preload the model.")
                == "Also, can we preload the model?")
        #expect(
            SentencePunctuationProcessor.apply(to: "Left align should be correct, right.")
                == "Left align should be correct, right?")
        #expect(
            SentencePunctuationProcessor.apply(to: "This works. Can we ship today.") == "This works. Can we ship today?"
        )

        // German true questions
        #expect(SentencePunctuationProcessor.apply(to: "Können wir das testen.") == "Können wir das testen?")
        #expect(SentencePunctuationProcessor.apply(to: "Ist das richtig") == "Ist das richtig?")
        #expect(
            SentencePunctuationProcessor.apply(to: "Wie kann man das verbessern.") == "Wie kann man das verbessern?")
        #expect(SentencePunctuationProcessor.apply(to: "Das passt so, oder.") == "Das passt so, oder?")

        // Abbreviations inside questions must not be split or turned into question marks
        #expect(
            SentencePunctuationProcessor.apply(to: "Did you meet Dr. Smith yesterday.")
                == "Did you meet Dr. Smith yesterday?"
        )
        #expect(
            SentencePunctuationProcessor.apply(to: "Können wir z.B. starten.")
                == "Können wir z.B. starten?"
        )
        #expect(
            SentencePunctuationProcessor.apply(to: "Can we use e.g. SwiftPM.")
                == "Can we use e.g. SwiftPM?"
        )

        // Declaratives, imperatives, and ellipses must stay periods
        #expect(
            SentencePunctuationProcessor.apply(to: "What I noticed is that it works.")
                == "What I noticed is that it works.")
        #expect(
            SentencePunctuationProcessor.apply(to: "When I stop dictating, it inserts a space.")
                == "When I stop dictating, it inserts a space.")
        #expect(SentencePunctuationProcessor.apply(to: "Have a look at the logs.") == "Have a look at the logs.")
        #expect(SentencePunctuationProcessor.apply(to: "Do this first.") == "Do this first.")
        #expect(SentencePunctuationProcessor.apply(to: "Should be fine.") == "Should be fine.")
        #expect(SentencePunctuationProcessor.apply(to: "Would be nice.") == "Would be nice.")
        #expect(SentencePunctuationProcessor.apply(to: "Doesn't matter.") == "Doesn't matter.")
        #expect(SentencePunctuationProcessor.apply(to: "Ist schon erledigt.") == "Ist schon erledigt.")
    }

    @Test("Spoken formatting commands create line breaks, paragraphs, and bullets while ignoring prose mentions")
    func spokenFormattingCommandsAndProseGuards() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings()

        #expect(
            DictationTextPipeline.process(
                "First sentence. New paragraph. Second sentence",
                model: model,
                settings: settings
            ) == "First sentence.\n\nSecond sentence."
        )
        #expect(
            DictationTextPipeline.process(
                "Tasks: bullet point check logs, bullet point run tests",
                model: model,
                settings: settings
            ) == "Tasks:\n- Check logs\n- Run tests"
        )
        #expect(
            DictationTextPipeline.process(
                "Erste Zeile, neue Zeile, zweite Zeile. Neuer Absatz. Das war alles",
                model: model,
                settings: settings
            ) == "Erste Zeile.\nZweite Zeile.\n\nDas war alles."
        )
        // Prose mentions preceded by determiners remain literal text.
        #expect(
            DictationTextPipeline.process(
                "Add a bullet point in a new paragraph on a new line.",
                model: model,
                settings: settings
            ) == "Add a bullet point in a new paragraph on a new line."
        )
        // Standalone formatting commands preserve newlines and do not gain trailing spaces.
        let standaloneParagraph = DictationTextPipeline.process("New paragraph", model: model, settings: settings)
        #expect(standaloneParagraph == "\n\n")
        #expect(DictationTextPipeline.insertionText(standaloneParagraph, settings: settings) == "\n\n")

        // Opt-out settings disable both spoken formatting and automatic punctuation.
        let disabled = DictationSettings(
            autoPunctuateSentences: false,
            spokenFormattingCommands: false
        )
        #expect(
            DictationTextPipeline.process("New line this is great", model: model, settings: disabled)
                == "New line this is great"
        )
    }

    @Test("Ordered lists convert sequential ordinals, explicit numbered cues, and auto-numbered items cleanly")
    func orderedListFormattingAndProseGuards() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings()

        // Sequential ordinals on separate lines or a single line convert to a numbered list.
        #expect(
            DictationTextPipeline.process(
                "First, check logs.\nSecond, run tests.\nThird, ship release.",
                model: model,
                settings: settings
            ) == "1. Check logs.\n2. Run tests.\n3. Ship release."
        )
        #expect(
            DictationTextPipeline.process(
                "Feedback: First, fast build. New line. Second, clear output. New line. Third, ready to ship.",
                model: model,
                settings: settings
            ) == "Feedback:\n1. Fast build.\n2. Clear output.\n3. Ready to ship."
        )
        #expect(
            DictationTextPipeline.process(
                "Erstens Logs prüfen. Zweitens Tests laufen lassen. Drittens veröffentlichen.",
                model: model,
                settings: settings
            ) == "1. Logs prüfen.\n2. Tests laufen lassen.\n3. Veröffentlichen."
        )

        // Single ordinal or noun-modifying prose stays literal.
        #expect(
            DictationTextPipeline.process("First, let's check the logs.", model: model, settings: settings)
                == "First, let's check the logs."
        )
        #expect(
            DictationTextPipeline.process(
                "First time I tried it, second time it worked.",
                model: model,
                settings: settings
            ) == "First time I tried it, second time it worked."
        )

        // Explicit numbered cues work individually (across pauses) and in groups without breaking prose.
        #expect(
            DictationTextPipeline.process("Number one, check the logs", model: model, settings: settings)
                == "1. Check the logs"
        )
        #expect(
            DictationTextPipeline.process("Number two, can we ship today.", model: model, settings: settings)
                == "2. Can we ship today?"
        )
        #expect(
            DictationTextPipeline.process(
                "Punkt eins, Datenbank prüfen. Punkt zwei, Tests starten.",
                model: model,
                settings: settings
            ) == "1. Datenbank prüfen.\n2. Tests starten."
        )
        #expect(
            DictationTextPipeline.process("This is the number one reason.", model: model, settings: settings)
                == "This is the number one reason."
        )
        #expect(
            DictationTextPipeline.process("Check item one before merging.", model: model, settings: settings)
                == "Check item one before merging."
        )

        // Auto-incrementing numbered point cue counts within an utterance.
        #expect(
            DictationTextPipeline.process(
                "Steps: numbered point check logs, numbered point run tests",
                model: model,
                settings: settings
            ) == "Steps:\n1. Check logs\n2. Run tests"
        )

        // Standalone numbered prefix preserves trailing space and skips adding a second space on insert.
        let standalonePrefix = DictationTextPipeline.process("Number one", model: model, settings: settings)
        #expect(standalonePrefix == "1. ")
        #expect(DictationTextPipeline.insertionText(standalonePrefix, settings: settings) == "1. ")

        // Inline numbered runs split cleanly onto separate list lines without touching decimals or versions.
        #expect(
            DictationTextPipeline.process(
                "Steps: 1. Check logs 2. Run tests 3. Ship build",
                model: model,
                settings: settings
            ) == "Steps:\n1. Check logs\n2. Run tests\n3. Ship build"
        )
        #expect(
            DictationTextPipeline.process(
                "1) Fast 2) Simple 3) Local",
                model: model,
                settings: settings
            ) == "1. Fast\n2. Simple\n3. Local"
        )
        #expect(
            DictationTextPipeline.process("Release 1.2 and 2.3 are live.", model: model, settings: settings)
                == "Release 1.2 and 2.3 are live."
        )
        #expect(
            DictationTextPipeline.process(
                "1. First, do A.\n2. Second, do B.",
                model: model,
                settings: settings
            ) == "1. First, do A.\n2. Second, do B."
        )
    }

    @Test("Spoken punctuation, brackets, quotes, symbols, and all caps format cleanly without prose collisions")
    func spokenPunctuationBracketsSymbolsAndAllCaps() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings()

        // Spoken punctuation and sentence capitalization
        #expect(
            DictationTextPipeline.process(
                "Are you sure. Question mark. Let's check",
                model: model,
                settings: settings
            ) == "Are you sure? Let's check."
        )
        #expect(
            DictationTextPipeline.process(
                "Shipped exclamation mark let's celebrate",
                model: model,
                settings: settings
            ) == "Shipped! Let's celebrate."
        )
        #expect(
            DictationTextPipeline.process(
                "Note, colon, check open parenthesis optional close parenthesis now.",
                model: model,
                settings: settings
            ) == "Note: check (optional) now."
        )
        #expect(
            DictationTextPipeline.process(
                "He said open quote hello world close quote.",
                model: model,
                settings: settings
            ) == "He said \"hello world\"."
        )
        #expect(
            DictationTextPipeline.process(
                "Bist du sicher Fragezeichen Klammer auf wichtig Klammer zu",
                model: model,
                settings: settings
            ) == "Bist du sicher? (wichtig)"
        )

        // Symbols and all caps
        #expect(
            DictationTextPipeline.process(
                "Contact alice at sign example.com or ping at sign bob.",
                model: model,
                settings: settings
            ) == "Contact alice@example.com or ping @bob."
        )
        #expect(
            DictationTextPipeline.process(
                "Use snake underscore case for read forward slash write and self hyphen hosted.",
                model: model,
                settings: settings
            ) == "Use snake_case for read/write and self-hosted."
        )
        #expect(
            DictationTextPipeline.process(
                "Mark this all caps wip with hashtag release.",
                model: model,
                settings: settings
            ) == "Mark this WIP with #release."
        )
        #expect(
            DictationTextPipeline.process(
                "Done. Hashtag v1 and open quote Wait! close quote",
                model: model,
                settings: settings
            ) == "Done. #v1 and \"Wait!\""
        )

        // Prose mentions and high-collision words stay literal
        #expect(
            DictationTextPipeline.process(
                "Add a question mark or a colon without a semicolon and write it in all caps.",
                model: model,
                settings: settings
            ) == "Add a question mark or a colon without a semicolon and write it in all caps."
        )
        #expect(
            DictationTextPipeline.process(
                "Send me a quote about that period and good point.",
                model: model,
                settings: settings
            ) == "Send me a quote about that period and good point."
        )
    }

    @Test("Scratch that self-correction drops the preceding clause while ignoring literal verb usage")
    func selfCorrectionScratchThatAndGuards() {
        let model = SpeechModelCatalog.defaultModel
        let settings = DictationSettings()

        #expect(
            DictationTextPipeline.process(
                "Send it to Bob, scratch that, send it to Alice.",
                model: model,
                settings: settings
            ) == "Send it to Alice."
        )
        #expect(
            DictationTextPipeline.process(
                "Keep this. Wrong thought, scratch that. Better thought.",
                model: model,
                settings: settings
            ) == "Keep this. Better thought."
        )
        #expect(
            DictationTextPipeline.process(
                "Keep this. Wrong thought, scratch that.",
                model: model,
                settings: settings
            ) == "Keep this."
        )
        #expect(
            DictationTextPipeline.process(
                "Are you coming? Scratch that, can you join?",
                model: model,
                settings: settings
            ) == "Can you join?"
        )
        #expect(
            DictationTextPipeline.process(
                "Keep this. Are you coming? Scratch that, can you join?",
                model: model,
                settings: settings
            ) == "Keep this. Can you join?"
        )
        #expect(
            DictationTextPipeline.process(
                "Wrong thought, scratch that.",
                model: model,
                settings: settings
            ).isEmpty
        )
        #expect(
            DictationTextPipeline.process(
                "Schreib an Bob, streich das, schreib an Alice.",
                model: model,
                settings: settings
            ) == "Schreib an Alice."
        )
        #expect(
            DictationTextPipeline.process(
                "Don't scratch that itch.",
                model: model,
                settings: settings
            ) == "Don't scratch that itch."
        )
        #expect(
            DictationTextPipeline.process(
                "I need to scratch that off my list.",
                model: model,
                settings: settings
            ) == "I need to scratch that off my list."
        )
    }

    @Test("Filler filter collapses stuttered function words while preserving emphasis and valid doubles")
    func stutteredFunctionWordDeduplication() {
        #expect(
            FillerWordFilter.removeFillers(
                from: "I I think we we should check the the logs.",
                languages: ["en"]
            ) == "I think we should check the logs."
        )
        #expect(
            FillerWordFilter.removeFillers(
                from: "Wir wir sollten das in in den Einstellungen prüfen.",
                languages: ["de"]
            ) == "Wir sollten das in den Einstellungen prüfen."
        )
        // Emphasis and grammatically valid doubles stay untouched.
        #expect(
            FillerWordFilter.removeFillers(
                from: "I know that that works and she had had enough, very very fast.",
                languages: ["en"]
            ) == "I know that that works and she had had enough, very very fast."
        )
        #expect(
            FillerWordFilter.removeFillers(
                from: "Die Leute, die die App nutzen, sagen ja ja.",
                languages: ["de"]
            ) == "Die Leute, die die App nutzen, sagen ja ja."
        )
        // Hyphenated compounds must not collapse adjacent words.
        #expect(
            FillerWordFilter.removeFillers(
                from: "It is built-in in Swift and runs on on-device models.",
                languages: ["en"]
            ) == "It is built-in in Swift and runs on on-device models."
        )
    }
}
