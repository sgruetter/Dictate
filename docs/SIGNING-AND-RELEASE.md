# Signing, Notarization, and Release Packaging

`Dictate` builds, signs inside-out, notarizes, and publishes Apple Silicon `.dmg` releases directly from your Mac using [Config/Info.plist](../Config/Info.plist), [Config/Dictate.entitlements](../Config/Dictate.entitlements), and the shell scripts under `scripts/`.

## Local Install

```bash
make install
```

`scripts/bundle-app.sh` compiles the `arm64` release binary, bundles `Dictate.app` (including `AppIcon.icns`, `LICENSE`, and `THIRD-PARTY-NOTICES.md`), and signs inside-out with Hardened Runtime (`--options runtime`). It selects a signing identity in this order:

1. `SIGN_IDENTITY` environment variable (if set).
2. First valid `Developer ID Application:` identity in Keychain.
3. First valid `Apple Development:` identity in Keychain (skipped when `REQUIRE_DEVELOPER_ID=1`).
4. Ad-hoc signature (`-`) as a fallback.

Using a persistent certificate (`Developer ID Application` or `Apple Development`) keeps the designated requirement stable across rebuilds so macOS preserves Microphone and Accessibility permissions.

## Building a Signed and Notarized `.dmg` Locally

To create a Gatekeeper-clean `.dmg` for other Macs, sign with a `Developer ID Application` certificate and notarize with Apple's `notarytool`:

1. Verify your `Developer ID Application` certificate is in Keychain:
   ```bash
   security find-identity -v -p codesigning
   ```
2. Store notarization credentials once in Keychain:
   ```bash
   xcrun notarytool store-credentials "dictate-notary" \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "app-specific-password"
   ```
3. Build, sign, notarize, staple (both `.app` and `.dmg`), verify with `spctl`, and generate SHA-256 checksums:
   ```bash
   APP_VERSION=0.1.0 REQUIRE_DEVELOPER_ID=1 NOTARY_PROFILE=dictate-notary make dmg
   ```

Output artifacts:

- `dist/Dictate-<version>-arm64.dmg`
- `dist/Dictate-<version>-arm64.dmg.sha256`

## Publishing a GitHub Release Locally

`make release-github` runs `make check`, builds and double-notarizes `Dictate-<version>-arm64.dmg` (requiring a `Developer ID Application` certificate and notarization credentials), creates and pushes the git tag, and uploads the `.dmg` and `.sha256` assets to GitHub Releases via `gh`:

```bash
VERSION=v0.1.0 NOTARY_PROFILE=dictate-notary make release-github
```

To use an App Store Connect API key instead of a Keychain notary profile:

```bash
VERSION=v0.1.0 \
APPLE_API_KEY_PATH=/path/to/AuthKey.p8 \
APPLE_API_KEY_ID=YOUR_KEY_ID \
APPLE_API_ISSUER_ID=YOUR_ISSUER_UUID \
make release-github
```

## Entitlements and Hardened Runtime

- `Config/Dictate.entitlements` enables only `com.apple.security.device.audio-input` so microphone capture works under Hardened Runtime (`--options runtime`).
- App Sandbox is disabled because system-wide `CGEventTap` global hotkeys and cross-app paste injection require direct Accessibility access outside the App Sandbox.
- `FluidAudio` is imported with `traits: []` so unused TTS, diarization, and prebuilt Rust `NemoTextProcessing` binaries are excluded.
