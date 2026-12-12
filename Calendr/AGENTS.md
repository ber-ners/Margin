# Margin app

- Keep window geometry, pointer tracking and nonactivating focus in AppKit. Preserve existing menu bar workflows.
- Inject providers, schedulers and clocks into view models. Expose read-only RxSwift observables and keep subscriptions in the owner's DisposeBag.
- Follow the existing feature directories. Keep Quick Capture local, preserve workspace migrations and avoid duplicate sources of truth.
- Use Strings.* for UI text. Edit the English strings first and follow the localization steps in CONTRIBUTING.md. Preserve existing translations.
- The Xcode target and Swift module retain the internal name Calendr. Use Margin for product names and release assets.
