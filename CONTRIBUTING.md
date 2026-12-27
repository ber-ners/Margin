# Developing Margin

Open `Calendr.xcodeproj` in Xcode 27 (Swift 6.4), select the shared **Calendr** scheme and choose your development team for Margin and its launcher. Enable WeatherKit on the app ID for a full signed build. Xcode manages package dependencies and the workspace lockfile.

Run once per clone to enable lightweight hooks.

```sh
git config --local core.hooksPath .githooks
```

Use a specific Conventional Commit such as `fix(inbox): preserve captures across relaunch`. Small, low-risk changes may be committed and pushed directly to `master`; use a topic branch for larger or risky changes, and a separate worktree when multiple Agents work in parallel. PR is optional; do not wait for cloud CI during routine development. Keep tests local and run the full `UnitTests` suite before a formal release. Margin CI uses native path filtering: documentation-only changes skip CI, while code changes run lint and the macOS UnitTests job. Archiving and packaging belong to Margin Release.

For a credential-free local build, use the command below. Replace `build` with `-testPlan UnitTests test` when needed. Ad-hoc builds omit the WeatherKit entitlement.

```sh
xcodebuild -project Calendr.xcodeproj -scheme Calendr -configuration Debug \
  -destination platform=macOS -xcconfig utils/AdHoc.xcconfig build
```

To verify the installed CLI contract and Skill installer without starting the app or using real data, compile the standalone CLI and run the local smoke tests:

```sh
scratch="$(mktemp -d)"
xcrun swiftc -swift-version 6 MarginCLI/*.swift -o "$scratch/marginctl"
python3 utils/test-margin-cli.py "$scratch/marginctl"
```

Use `-only-testing:CalendrTests/AgentServiceTests -only-testing:CalendrTests/AgentIPCServerTests` with the Xcode test command to verify the local API and SQLite journal.

## Localization

Generated strings are checked in. Only when editing localizations, run the following from the repository root with SwiftGen installed. Review translations and MISSING_TRANSLATIONS.md before committing.

```sh
SRCROOT="$PWD" TARGET_NAME=Calendr swift Calendr/Tools/SyncLocalizations.swift
PROJECT_DIR="$PWD" TARGET_NAME=Calendr swiftgen --config Calendr/Config/swiftgen.yml
```

## Release

Run **Margin Release** on master with the default dry run first. Leave the version blank to compute it from reachable stable Margin tags and Conventional Commits. Breaking changes increment major, features increment minor, and fixes, performance changes and reverts increment patch. Use `python3 utils/release.py` to preview. An explicit stable X.Y.Z overrides calculation.

Formal releases are driven by a pushed `margin-vX.Y.Z` tag on a verified master commit. For an Agent-assisted release, the user's instruction **“发布新版本” / “publish a new release”** means: fetch latest `origin/master` and all tags, verify the target commit's Margin CI is green, run `utils/release.py` to compute the next SemVer version and notes, stop if there is no releasable change (`BUMP=none`), verify the version exceeds the latest stable tag and no tag/Release conflicts exist, then create and push the annotated `margin-vX.Y.Z` tag. Do not create the GitHub Release manually: the tag-triggered **Margin Release** workflow uploads the existing Release notes and packages to GitHub Releases.

**Margin Release** uses the fixed project-owned `Margin Code Signing` certificate by default for both manual `workflow_dispatch` and `margin-vX.Y.Z` tag releases. `Margin.app` runs unsandboxed with Hardened Runtime (so local CLI tools and the built-in AI assistant can launch user-installed agents, storing workspace data in `~/Library/Application Support/Margin/`), while the nested `MarginLauncher.app` keeps its sandboxed login-item entitlements. Restricted provisioning capabilities such as WeatherKit are omitted in fixed/ad-hoc builds, and `MACOS_SIGN_P12_BASE64` and `MACOS_SIGN_P12_PASSWORD` are required in GitHub Actions Secrets (with optional `MARGIN_ED25519_PRIVATE_KEY_BASE64` for signed `update.txt` metadata). The packaging script signs inside-out (Frameworks, `marginctl`, `MarginLauncher.app`, then `Margin.app`); a missing secret or identity fails closed and never falls back to an ad-hoc package. Disable `dry_run` (or push an authorized `margin-vX.Y.Z` tag) to publish the versioned `.zip`, `.dmg`, `.sha256` files, and `update.txt` (including `ARCHIVE_SHA256` and optional Ed25519 signature) directly to GitHub Releases. The in-app updater checks the exact version, minimum OS, `ARCHIVE_SHA256`, optional Ed25519 signature, and bundle code signature.

### Fixed self-signed certificate

For a stable release identity without an Apple Developer account, generate the long-lived certificate once and keep it outside the repository and outside Margin's application data directories, for example in `~/Library/Application Support/MarginSigning/` with `0700` directory permissions:

```sh
mkdir -p "$HOME/Library/Application Support/MarginSigning"
bash utils/create-macos-signing-cert.sh "$HOME/Library/Application Support/MarginSigning/margin-code-signing.p12"
```

Store the `.p12` and password as `MACOS_SIGN_P12_BASE64` and `MACOS_SIGN_P12_PASSWORD` in GitHub Actions Secrets, and make a separate encrypted backup of both values. Never commit, paste, or upload the private key or password. **Margin Release** imports the certificate into a temporary Keychain in the ephemeral runner, looks up the untrusted `Margin Code Signing` identity by name without trusting it on the runner, signs Frameworks, `marginctl`, and the nested launcher before the app bundle, and verifies the packaged ZIP/DMG signatures and entitlements. Fixed signing is the default for both manual dispatch and tag releases; set `sign_mode: adhoc` only for an explicit local/ad-hoc dry run, or `sign_mode: developerid` when using Apple notarization.

Releases signed this way are **not notarized**: first launch needs the System Settings approval documented in the README. The updater verifies the archive SHA-256 and bundle signature, so an ad-hoc v0.1.1 build can update to a fixed-certificate build and fixed builds can update to each other.

### Developer ID (optional)

If you later choose to ship a Developer ID–signed and notarized release via `workflow_dispatch` (`notarize: true` / `sign_mode: developerid`), configure these GitHub Actions secrets:

- `DEVELOPER_ID_APPLICATION_P12` (base64) and `DEVELOPER_ID_APPLICATION_P12_PASSWORD`
- `MARGIN_DEVELOPER_ID_PROFILE_BASE64` for `io.github.ber-ners.Margin` with WeatherKit
- `MARGIN_NOTARY_TEAM_ID`, `MARGIN_NOTARY_APPLE_ID` and `MARGIN_NOTARY_APP_PASSWORD`

For upgrades from the old bundle ID, follow [workspace migration](README.md#moving-from-an-earlier-margin-build).
