import AppKit
import DictateCore
import Foundation
import SwiftUI

private struct AppReleaseInfo: Sendable {
    let shortVersion: String
    let buildNumber: String
    let copyright: String?
    let release: ChangelogRelease?
    let updatedDate: Date?

    static let current = load()

    private static func load(bundle: Bundle = .main) -> AppReleaseInfo {
        let shortVersion =
            bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let buildNumber = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let copyright = bundle.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String

        let release: ChangelogRelease?
        if let changelogURL = bundle.url(forResource: "CHANGELOG", withExtension: "md"),
            let markdown = try? String(contentsOf: changelogURL, encoding: .utf8)
        {
            release = ChangelogParser.release(forVersion: shortVersion, in: markdown)
        } else {
            release = nil
        }

        let bundleModificationDate =
            (try? bundle.bundleURL.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
        let updatedDate = release?.releaseDate() ?? bundleModificationDate

        return AppReleaseInfo(
            shortVersion: shortVersion,
            buildNumber: buildNumber,
            copyright: copyright,
            release: release,
            updatedDate: updatedDate
        )
    }

    var versionMetadataLine: String {
        let versionPart = "Version \(shortVersion) (\(buildNumber))"
        guard let updatedDate else {
            return versionPart
        }
        let formattedDate = updatedDate.formatted(date: .abbreviated, time: .omitted)
        return "\(versionPart) · Updated \(formattedDate)"
    }
}

struct AboutSettingsView: View {
    private static let repositoryURLString = "https://github.com/sgruetter/dictate"
    private static let releasesURLString = "https://github.com/sgruetter/dictate/releases"
    private static let issuesURLString = "https://github.com/sgruetter/dictate/issues"

    let coordinator: DictationCoordinator
    private let releaseInfo = AppReleaseInfo.current

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Dictate")
                            .font(.title2.weight(.semibold))

                        Text(releaseInfo.versionMetadataLine)
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        Text("Local voice dictation on Apple Silicon.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }

            Section("Updates") {
                if let availableVersion = coordinator.updateCapabilities.availableUpdateVersion {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.accentColor)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Dictate v\(availableVersion) is available")
                                .font(.headline)
                            Text("Install and relaunch Dictate.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Button("Install Update…") {
                            coordinator.checkForUpdates()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(10)
                    .background(
                        Color.accentColor.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 1)
                    )
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Software updates")
                            .font(.body)
                        Text(updateStatusSubtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Check for Updates…") {
                        coordinator.checkForUpdates()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!coordinator.updateCapabilities.canCheckForUpdates)
                }

                if coordinator.updateCapabilities.isConfigured {
                    Toggle(
                        "Automatically install updates",
                        isOn: Binding(
                            get: { coordinator.updateCapabilities.automaticallyUpdates },
                            set: { coordinator.setAutomaticallyUpdates($0) }
                        )
                    )
                }
            }

            Section {
                if let release = releaseInfo.release, !release.sections.isEmpty {
                    ForEach(Array(release.sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 6) {
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(.headline)
                            }
                            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    formattedMarkdownText(item)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                    }
                } else {
                    Text("Release notes for this build are available on GitHub.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } header: {
                HStack {
                    Text("What's New in v\(releaseInfo.shortVersion)")
                    Spacer()
                    if let releasesURL = URL(string: Self.releasesURLString) {
                        Link(destination: releasesURL) {
                            HStack(spacing: 3) {
                                Text("All Releases")
                                Image(systemName: "arrow.up.right")
                                    .imageScale(.small)
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }

            Section {
                externalLinkRow(
                    title: "GitHub Repository",
                    subtitle: "Documentation, source code, and setup guide",
                    urlString: Self.repositoryURLString
                )
                externalLinkRow(
                    title: "Releases",
                    subtitle: "Full release history and downloadable builds",
                    urlString: Self.releasesURLString
                )
                externalLinkRow(
                    title: "Report an Issue",
                    subtitle: "Bug reports and feature requests on GitHub",
                    urlString: Self.issuesURLString
                )
            } header: {
                Text("More Info")
            } footer: {
                if let copyright = releaseInfo.copyright, !copyright.isEmpty {
                    SettingsSectionFooter(copyright)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var updateStatusSubtitle: String {
        guard coordinator.updateCapabilities.isConfigured else {
            return "Updates are unavailable in this build."
        }
        if let lastCheckDate = coordinator.updateCapabilities.lastCheckDate {
            let formatted = lastCheckDate.formatted(.relative(presentation: .named))
            return "Last checked \(formatted)."
        }
        return "Checks GitHub Releases for signed updates."
    }

    private func formattedMarkdownText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        if let attributed = try? AttributedString(markdown: raw, options: options) {
            return Text(attributed)
        }
        return Text(raw)
    }

    @ViewBuilder
    private func externalLinkRow(title: String, subtitle: String, urlString: String) -> some View {
        if let url = URL(string: urlString) {
            Link(destination: url) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
