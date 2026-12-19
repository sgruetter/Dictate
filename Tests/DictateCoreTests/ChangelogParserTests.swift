import DictateCore
import Foundation
import Testing

@Suite("ChangelogParser")
struct ChangelogParserTests {
    @Test("Parses Keep a Changelog releases, sections, multi-line bullets, and stops at reference links")
    func parsesStandardChangelog() throws {
        let markdown = """
            # Changelog

            All notable changes are listed here.

            ## [Unreleased]

            ### Added

            - Pending change.

            ## [0.3.0] - 2026-12-19

            ### Added

            - Added `Parakeet Ultra` to the catalog.
            - Added **Auto-punctuate**
              with multi-line continuation.

            ### Fixed

            - Fixed startup latency.

            ## [0.2.3] - 2026-12-18

            ### Changed

            - Reorganized Settings.

            [0.3.0]: https://github.com/sgruetter/dictate/compare/v0.2.3...v0.3.0
            [0.2.3]: https://github.com/sgruetter/dictate/releases/tag/v0.2.3
            """

        let releases = ChangelogParser.parse(markdown)
        #expect(releases.count == 3)
        #expect(releases[0].version == "Unreleased")
        #expect(releases[0].dateString == nil)

        let release = try #require(ChangelogParser.release(forVersion: "v0.3.0", in: markdown))
        #expect(release.version == "0.3.0")
        #expect(release.dateString == "2026-12-19")
        #expect(release.sections.count == 2)
        #expect(
            release.sections[0]
                == ChangelogSection(
                    title: "Added",
                    items: [
                        "Added `Parakeet Ultra` to the catalog.",
                        "Added **Auto-punctuate** with multi-line continuation.",
                    ]
                )
        )
        #expect(
            release.sections[1]
                == ChangelogSection(
                    title: "Fixed",
                    items: ["Fixed startup latency."]
                )
        )

        #expect(ChangelogParser.release(forVersion: "0.9.9", in: markdown) == nil)
    }

    @Test("Resolves ISO release dates in local calendar without timezone shift and rejects invalid dates")
    func resolvesCalendarDateSafely() throws {
        let valid = ChangelogRelease(version: "0.3.0", dateString: "2026-12-19", sections: [])
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))

        let date = try #require(valid.releaseDate(in: pacific))
        let components = pacific.dateComponents([.year, .month, .day], from: date)
        #expect(components.year == 2026)
        #expect(components.month == 12)
        #expect(components.day == 19)

        let invalidMarkdown = """
            ## [0.3.0] - 2026-02-30

            ### Added

            - Invalid date entry.
            """
        let invalidRelease = try #require(ChangelogParser.release(forVersion: "0.3.0", in: invalidMarkdown))
        #expect(invalidRelease.dateString == nil)
        #expect(invalidRelease.releaseDate(in: pacific) == nil)
    }

    @Test("Handles bullets without subsection headings and omits empty sections")
    func handlesHeadlessBulletsAndEmptySections() throws {
        let markdown = """
            ## [1.0.0] - 2026-12-20

            - Direct top-level release highlight.

            ### Added

            ### Fixed

            - Resolved crash on wake.
            """

        let release = try #require(ChangelogParser.release(forVersion: "1.0.0", in: markdown))
        #expect(
            release.sections == [
                ChangelogSection(title: "", items: ["Direct top-level release highlight."]),
                ChangelogSection(title: "Fixed", items: ["Resolved crash on wake."]),
            ]
        )
    }

    @Test("Parses repository CHANGELOG.md for current release section")
    func parsesRealRepositoryChangelog() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let changelogURL = repoRoot.appendingPathComponent("CHANGELOG.md")
        let markdown = try String(contentsOf: changelogURL, encoding: .utf8)

        let release = try #require(ChangelogParser.release(forVersion: "0.3.0", in: markdown))
        #expect(release.dateString == "2026-12-19")
        #expect(release.sections.map(\.title) == ["Added", "Changed", "Fixed"])
        #expect(!release.sections.allSatisfy { $0.items.isEmpty })
    }
}
