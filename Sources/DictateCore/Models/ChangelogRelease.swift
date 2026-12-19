import Foundation

public struct ChangelogSection: Equatable, Hashable, Sendable {
    public let title: String
    public let items: [String]

    public init(title: String, items: [String]) {
        self.title = title
        self.items = items
    }
}

public struct ChangelogRelease: Equatable, Hashable, Sendable {
    public let version: String
    public let dateString: String?
    public let sections: [ChangelogSection]

    public init(version: String, dateString: String?, sections: [ChangelogSection]) {
        self.version = version
        self.dateString = dateString
        self.sections = sections
    }

    public func releaseDate(in calendar: Calendar = .current) -> Date? {
        guard let dateString, let components = ChangelogParser.parseISODateComponents(dateString) else {
            return nil
        }
        return calendar.date(from: components)
    }
}

public enum ChangelogParser {
    public static func parse(_ markdown: String) -> [ChangelogRelease] {
        var releases: [ChangelogRelease] = []
        var currentVersion: String?
        var currentDateString: String?
        var currentSections: [ChangelogSection] = []
        var activeSectionTitle = ""
        var activeSectionItems: [String] = []

        func flushSection() {
            guard !activeSectionItems.isEmpty else {
                return
            }
            currentSections.append(ChangelogSection(title: activeSectionTitle, items: activeSectionItems))
            activeSectionItems = []
        }

        func flushRelease() {
            flushSection()
            guard let version = currentVersion else {
                return
            }
            releases.append(
                ChangelogRelease(
                    version: version,
                    dateString: currentDateString,
                    sections: currentSections
                )
            )
            currentVersion = nil
            currentDateString = nil
            currentSections = []
            activeSectionTitle = ""
        }

        let lines = markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for rawLine in lines {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if isReferenceLinkDefinition(trimmed) {
                flushRelease()
                break
            }

            if let heading = parseReleaseHeading(trimmed) {
                flushRelease()
                currentVersion = heading.version
                currentDateString = heading.dateString
                continue
            }

            guard currentVersion != nil else {
                continue
            }

            if trimmed.hasPrefix("### ") {
                flushSection()
                activeSectionTitle = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                continue
            }

            if line.hasPrefix("- ") {
                let item = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !item.isEmpty {
                    activeSectionItems.append(item)
                }
                continue
            }

            if line.hasPrefix("  ") || line.hasPrefix("\t"), !trimmed.isEmpty, !activeSectionItems.isEmpty {
                let lastIndex = activeSectionItems.count - 1
                activeSectionItems[lastIndex] += " " + trimmed
            }
        }

        flushRelease()
        return releases
    }

    public static func release(forVersion version: String, in markdown: String) -> ChangelogRelease? {
        let normalized = normalizeVersion(version)
        guard !normalized.isEmpty else {
            return nil
        }
        return parse(markdown).first { normalizeVersion($0.version) == normalized }
    }

    static func parseISODateComponents(_ value: String) -> DateComponents? {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
            parts[0].count == 4,
            parts[1].count == 2,
            parts[2].count == 2,
            let year = Int(parts[0]),
            let month = Int(parts[1]),
            let day = Int(parts[2])
        else {
            return nil
        }

        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = gregorian.date(from: components) else {
            return nil
        }
        let roundTrip = gregorian.dateComponents([.year, .month, .day], from: date)
        guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
            return nil
        }
        return components
    }

    private static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func isReferenceLinkDefinition(_ trimmedLine: String) -> Bool {
        guard trimmedLine.hasPrefix("["),
            let closingBracket = trimmedLine.firstIndex(of: "]")
        else {
            return false
        }
        let afterBracket = trimmedLine[trimmedLine.index(after: closingBracket)...]
        return afterBracket.hasPrefix(": ") || afterBracket.hasPrefix(":\t")
    }

    private static func parseReleaseHeading(_ trimmedLine: String) -> (version: String, dateString: String?)? {
        guard trimmedLine.hasPrefix("## ["),
            let closingBracket = trimmedLine.firstIndex(of: "]")
        else {
            return nil
        }
        let versionStart = trimmedLine.index(trimmedLine.startIndex, offsetBy: 4)
        let version = String(trimmedLine[versionStart..<closingBracket]).trimmingCharacters(in: .whitespaces)
        guard !version.isEmpty else {
            return nil
        }

        let remainder = String(trimmedLine[trimmedLine.index(after: closingBracket)...])
            .trimmingCharacters(in: .whitespaces)
        guard remainder.hasPrefix("-") else {
            return (version, nil)
        }
        let candidateDate = String(remainder.dropFirst()).trimmingCharacters(in: .whitespaces)
        let validDate = parseISODateComponents(candidateDate) != nil ? candidateDate : nil
        return (version, validDate)
    }
}
