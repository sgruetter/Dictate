# Signing, Notarization, and Release Packaging

`Dictate` uses [Config/Info.plist](../Config/Info.plist), [Config/Dictate.entitlements](../Config/Dictate.entitlements), shell scripts under `scripts/`, and GitHub Actions workflows under `.github/workflows/` to build, sign inside-out, double-notarize, and publish Apple Silicon `.dmg` releases.

## Automated GitHub Releases (Recommended)

Before tagging a release, replace `## [Unreleased]` in [CHANGELOG.md](../CHANGELOG.md) with a dated `## [X.Y.Z] - YYYY-MM-DD` section (leaving no empty `Unreleased` heading) and update `CFBundleShortVersionString` in `Config/Info.plist`. Pushing a semantic version tag (`git tag v0.2.0 && git push origin v0.2.0`) triggers [.github/workflows/release.yml](../.github/workflows/release.yml) on `macos-26` (`arm64`). The workflow validates `CHANGELOG.md` via `scripts/check-changelog.sh` and extracts that version's release notes, runs `make check`, imports your `Developer ID Application` certificate into an isolated temporary keychain, signs and double-notarizes both `Dictate.app` and `Dictate-<version>-arm64.dmg`, verifies Gatekeeper (`spctl --assess`), generates `Dictate-<version>-arm64.dmg.sha256` and signed `appcast.xml`, deletes temporary credentials, and publishes the GitHub Release.

Configure these repository secrets under **Settings -> Secrets and variables -> Actions**:

- `DEVELOPER_ID_CERT_P12_BASE64`: Base64-encoded `.p12` export of your `Developer ID Application` certificate and private key.
- `DEVELOPER_ID_CERT_PASSWORD`: Password used when exporting the `.p12` file.
- `APPLE_API_KEY_P8_BASE64`: Base64-encoded App Store Connect API private key (`.p8`).
- `APPLE_API_KEY_ID`: App Store Connect API Key ID.
- `APPLE_API_ISSUER_ID`: App Store Connect Issuer UUID.
- `DEVELOPER_ID_IDENTITY` (optional): Exact certificate Common Name if multiple Developer ID certificates exist in the `.p12`.
- `SPARKLE_PRIVATE_KEY`: EdDSA (`ed25519`) private key for signing Sparkle `appcast.xml` releases.

### One-Time Sparkle Key Setup

Sparkle 2 verifies every release archive with an EdDSA signature in addition to Apple Developer ID code signing. Generate one key pair locally using Sparkle's bundled tool:

```bash
swift package resolve
.build/artifacts/sparkle/Sparkle/bin/generate_keys
```

1. Copy the printed public key into `SUPublicEDKey` in `Config/Info.plist` and commit that public key.
2. Export the private key once (`generate_keys -x /tmp/sparkle-private-key`), add its contents to the `SPARKLE_PRIVATE_KEY` GitHub Actions repository secret, and immediately delete the temporary file (`rm -f /tmp/sparkle-private-key`). Never commit the private key.
3. On every `v*` release, `scripts/generate-appcast.sh` signs the notarized DMG and uploads `appcast.xml` alongside the DMG so `Dictate` discovers updates from `https://github.com/sgruetter/dictate/releases/latest/download/appcast.xml`.

## Local Install

```bash
make install
```

`scripts/bundle-app.sh` compiles the `arm64` release binary (linked with `-platform_version` against the active Xcode macOS SDK while keeping `LSMinimumSystemVersion`), embeds `Sparkle.framework`, bundles `Dictate.app` (including `AppIcon.icns`, `LICENSE`, `THIRD-PARTY-NOTICES.md`, and `CHANGELOG.md`), and signs every nested Sparkle helper and bundle inside-out with Hardened Runtime (`--options runtime`). It selects a signing identity in this order:

1. `SIGN_IDENTITY` environment variable (if set).
2. First valid `Developer ID Application:` identity in Keychain.
3. First valid `Apple Development:` identity in Keychain (skipped when `REQUIRE_DEVELOPER_ID=1`).
4. Ad-hoc signature (`-`) as a fallback.

Using a persistent certificate (`Developer ID Application` or `Apple Development`) keeps the designated requirement stable across rebuilds so macOS preserves Microphone and Accessibility permissions.

## Building or Publishing Locally

To build a signed and notarized `.dmg` locally:

```bash
APP_VERSION=0.1.0 REQUIRE_DEVELOPER_ID=1 NOTARY_PROFILE=dictate-notary make dmg
```

To build, sign, notarize, tag, and publish locally via `gh` instead of GitHub Actions:

```bash
VERSION=v0.1.0 NOTARY_PROFILE=dictate-notary make release-github
```

## Entitlements and Hardened Runtime

- `Config/Dictate.entitlements` enables only `com.apple.security.device.audio-input` so microphone capture works under Hardened Runtime (`--options runtime`).
- App Sandbox is disabled because system-wide `CGEventTap` global hotkeys and cross-app paste injection require direct Accessibility access outside the App Sandbox.
- `FluidAudio` is imported with `traits: []` so unused TTS, diarization, and prebuilt Rust `NemoTextProcessing` binaries are excluded.
