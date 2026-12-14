# Developing Margin

Open `Calendr.xcodeproj` in Xcode 27 (Swift 6.4), select the shared **Calendr** scheme and choose your development team for Margin and its launcher. Enable WeatherKit on the app ID for a full signed build. Xcode manages package dependencies and the workspace lockfile.

Run once per clone to enable lightweight hooks.

```sh
git config --local core.hooksPath .githooks
```

Use a topic branch and a specific Conventional Commit such as `fix(inbox): preserve captures across relaunch`. Open a PR against master. Margin CI checks commits and release logic on Linux. The macOS job runs UnitTests in Debug. Archiving and packaging belong to Margin Release.

For a credential-free local build, use the command below. Replace `build` with `-testPlan UnitTests test` when needed. Ad-hoc builds omit the WeatherKit entitlement.

```sh
xcodebuild -project Calendr.xcodeproj -scheme Calendr -configuration Debug \
  -destination platform=macOS -xcconfig utils/AdHoc.xcconfig build
```

## Localization

Generated strings are checked in. Only when editing localizations, run the following from the repository root with SwiftGen installed. Review translations and MISSING_TRANSLATIONS.md before committing.

```sh
SRCROOT="$PWD" TARGET_NAME=Calendr swift Calendr/Tools/SyncLocalizations.swift
PROJECT_DIR="$PWD" TARGET_NAME=Calendr swiftgen --config Calendr/Config/swiftgen.yml
```

## Release

Run **Margin Release** on master with the default dry run first. Leave the version blank to compute it from reachable stable Margin tags and Conventional Commits. Breaking changes increment major, features increment minor, and fixes, performance changes and reverts increment patch. Use `python3 utils/release.py` to preview. An explicit stable X.Y.Z overrides calculation.

By default, **Margin Release** packages an **ad-hoc signed** release (`utils/AdHoc.xcconfig`) with **zero Apple Developer secrets required** and keeps App Sandbox + security-scoped bookmark entitlements (`Calendr/Config/Calendr.AdHoc.entitlements`) while omitting restricted provisioning capabilities such as WeatherKit. Disable `dry_run` (or push an authorized `margin-vX.Y.Z` tag) to publish the versioned `.zip`, `.dmg`, `.sha256` files, and `update.txt` (including `ARCHIVE_SHA256`) directly to GitHub Releases. The in-app updater checks the exact version, minimum OS, `ARCHIVE_SHA256`, and bundle code signature.

### Fixed self-signed certificate

For a stable release identity without an Apple Developer account, generate the long-lived certificate once and keep it only in GitHub Actions Secrets:

```sh
bash utils/create-macos-signing-cert.sh margin-code-signing.p12
```

Set `MACOS_SIGN_P12_BASE64` (base64 of the `.p12`) and `MACOS_SIGN_P12_PASSWORD`, then dispatch **Margin Release** with `sign_mode: fixed`. The workflow imports the certificate into a temporary Keychain, trusts it only for code signing in that ephemeral runner, re-signs the nested launcher before the app bundle, and fails closed if the identity or secrets are missing — it never falls back to ad-hoc. The default `sign_mode: adhoc` is unchanged until upgrade compatibility is verified.

Releases signed this way are **not notarized**: first launch needs the System Settings approval documented in the README. The updater verifies the archive SHA-256 and bundle signature, so an ad-hoc v0.1.1 build can update to a fixed-certificate build and fixed builds can update to each other.

### Developer ID (optional)

If you later choose to ship a Developer ID–signed and notarized release via `workflow_dispatch` (`notarize: true` / `sign_mode: developerid`), configure these GitHub Actions secrets:

- `DEVELOPER_ID_APPLICATION_P12` (base64) and `DEVELOPER_ID_APPLICATION_P12_PASSWORD`
- `MARGIN_DEVELOPER_ID_PROFILE_BASE64` for `io.github.ber-ners.Margin` with WeatherKit
- `MARGIN_NOTARY_TEAM_ID`, `MARGIN_NOTARY_APPLE_ID` and `MARGIN_NOTARY_APP_PASSWORD`

### Homebrew tap

Every release packages a generated `dist/margin.rb` cask using the exact release version and ZIP SHA-256. Publish it as `Casks/margin.rb` in `ber-ners/homebrew-tap` so `brew install --cask ber-ners/tap/margin` stays in sync, then verify with `brew audit --cask ber-ners/tap/margin`. The cask does not remove quarantine automatically; it only prints a first-launch caveat.

For upgrades from the old bundle ID, follow [workspace migration](README.md#moving-from-an-earlier-margin-build).
