//
//  AboutViewController.swift
//  Calendr
//
//  Created by Paker on 18/02/2021.
//

import Cocoa
import RxSwift

class AboutViewController: NSViewController, SettingsUI {

    private let licensesButton: NSButton
    private let whatsNewButton: NSButton
    private let newVersionButton: NSButton
    private let autoCheckForUpdatesCheckbox: Checkbox
    private let updateProgressBanner = UpdateProgressBannerView()
    private let progressDisclosureContainer = NSView()
    private var progressDisclosureHeight: NSLayoutConstraint?
    private let disclosureRunner = MotionRunner()
    private var isBannerRevealed = false
    private let autoUpdater: AutoUpdating
    private let viewModel: SettingsViewModel
    private let isFocusSessionActive: Observable<Bool>
    private let onShowWhatsNew: (() -> Void)?

    private let disposeBag = DisposeBag()

    init(
        autoUpdater: AutoUpdating,
        settingsViewModel: SettingsViewModel,
        isFocusSessionActive: Observable<Bool> = .just(false),
        onShowWhatsNew: (() -> Void)? = nil
    ) {

        self.autoUpdater = autoUpdater
        self.viewModel = settingsViewModel
        self.isFocusSessionActive = isFocusSessionActive
        self.onShowWhatsNew = onShowWhatsNew

        licensesButton = NSButton()
        licensesButton.title = Strings.About.licensesButton
        licensesButton.bezelStyle = .accessoryBarAction
        licensesButton.setContentHuggingPriority(.required, for: .horizontal)
        licensesButton.setAccessibilityLabel(Strings.About.licensesLabel)
        licensesButton.setAccessibilityHelp(Strings.About.licensesHelp)
        licensesButton.setAccessibilityIdentifier("about.licensesButton")

        whatsNewButton = NSButton()
        whatsNewButton.title = Strings.WhatsNew.aboutButton
        whatsNewButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        whatsNewButton.imagePosition = .imageLeading
        whatsNewButton.bezelStyle = .accessoryBarAction
        whatsNewButton.setContentHuggingPriority(.required, for: .horizontal)
        whatsNewButton.setAccessibilityLabel(Strings.WhatsNew.aboutButton)
        whatsNewButton.setAccessibilityIdentifier("about.whatsNewButton")

        newVersionButton = NSButton()
        newVersionButton.setContentHuggingPriority(.required, for: .horizontal)
        newVersionButton.setAccessibilityIdentifier("about.checkForUpdatesButton")

        autoCheckForUpdatesCheckbox = Checkbox(title: Strings.AutoUpdate.checkAutomatically)
        autoCheckForUpdatesCheckbox.setContentHuggingPriority(.required, for: .horizontal)
        autoCheckForUpdatesCheckbox.setAccessibilityIdentifier("about.autoUpdateCheckbox")

        super.init(nibName: nil, bundle: nil)

        licensesButton.target = self
        licensesButton.action = #selector(showLicenses)

        whatsNewButton.target = self
        whatsNewButton.action = #selector(showWhatsNew)
        whatsNewButton.isHidden = onShowWhatsNew == nil

        newVersionButton.target = self
        newVersionButton.refusesFirstResponder = true
        newVersionButton.bezelStyle = .rounded

        updateProgressBanner.onCancelDownload = { [weak self] in
            self?.autoUpdater.cancelDownload()
        }
        updateProgressBanner.onSkipVersion = { [weak self] in
            self?.autoUpdater.skipCurrentVersion()
        }
        updateProgressBanner.onOpenReleasePage = { url in
            NSWorkspace.shared.open(url)
        }
        updateProgressBanner.onHeightChanged = { [weak self] in
            guard let self else { return }
            self.setBannerRevealed(
                self.updateProgressBanner.presentationState.isVisible,
                animated: MarginMotion.canAnimate(in: self.view)
            )
        }

        setUpBindings()
    }

    override func viewDidLoad() {

        super.viewDidLoad()

        var appVersion = BuildConfig.appVersion

        if BuildConfig.buildNumber != "1" {
            appVersion.append(" (\(BuildConfig.buildNumber))")
        }

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.size(equalTo: 72)
        let titleLabel = Label(text: "Margin", font: .systemFont(ofSize: 24, weight: .bold))
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setAccessibilityIdentifier("about.appTitle")
        let version = Label(text: appVersion, font: .systemFont(ofSize: 12, weight: .medium), color: .secondaryLabelColor)
        version.setContentHuggingPriority(.required, for: .horizontal)
        let name = NSStackView(views: [titleLabel, version, .spacer]).with(alignment: .firstBaseline).with(spacing: 8)
        let subtitle = Label(text: Strings.About.subtitle, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        subtitle.lineBreakMode = .byWordWrapping
        subtitle.maximumNumberOfLines = 0
        subtitle.setAccessibilityIdentifier("about.appSubtitle")
        let identity = makeFullWidthStack([name, subtitle], spacing: 4)
        let product = NSStackView(views: [icon, identity]).with(alignment: .centerY).with(spacing: 16)

        let updatesRow = NSStackView(views: [autoCheckForUpdatesCheckbox, .spacer, newVersionButton])
            .with(alignment: .centerY)

        progressDisclosureContainer.wantsLayer = true
        progressDisclosureContainer.clipsToBounds = true
        progressDisclosureContainer.alphaValue = 0
        progressDisclosureContainer.isHidden = true
        progressDisclosureContainer.addSubview(updateProgressBanner)
        updateProgressBanner.translatesAutoresizingMaskIntoConstraints = false
        let bannerBottom = updateProgressBanner.bottomAnchor.constraint(equalTo: progressDisclosureContainer.bottomAnchor)
        bannerBottom.priority = .defaultLow
        NSLayoutConstraint.activate([
            updateProgressBanner.topAnchor.constraint(equalTo: progressDisclosureContainer.topAnchor, constant: 12),
            updateProgressBanner.leadingAnchor.constraint(equalTo: progressDisclosureContainer.leadingAnchor),
            updateProgressBanner.trailingAnchor.constraint(equalTo: progressDisclosureContainer.trailingAnchor),
            bannerBottom
        ])
        let disclosureHeight = progressDisclosureContainer.heightAnchor.constraint(equalToConstant: 0)
        disclosureHeight.isActive = true
        progressDisclosureHeight = disclosureHeight

        let updates = makeFullWidthStack([updatesRow, progressDisclosureContainer], spacing: 0)
        var creditItems: [NSView] = [licensesButton]
        if onShowWhatsNew != nil {
            creditItems.append(whatsNewButton)
        }
        creditItems.append(.spacer)
        let credits = NSStackView(views: creditItems).with(alignment: .centerY).with(spacing: 8)
        installSections([makeCard(product), makeCard(updates), credits])
        applyPresentationState(updateProgressBanner.presentationState, animated: false)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        disclosureRunner.finishAll()
    }

    private func setUpBindings() {

        Observable
            .combineLatest(autoUpdater.status, autoUpdater.downloadProgress, autoUpdater.releaseDetails)
            .map(UpdatePresentationState.make(status:progress:details:))
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .bind { [weak self] state in
                guard let self else { return }
                self.applyPresentationState(state, animated: MarginMotion.canAnimate(in: self.view))
            }
            .disposed(by: disposeBag)

        isFocusSessionActive
            .distinctUntilChanged()
            .observe(on: MainScheduler.instance)
            .bind { [weak self] active in
                self?.updateProgressBanner.setFocusSessionActive(active)
            }
            .disposed(by: disposeBag)

        bind(
            control: autoCheckForUpdatesCheckbox,
            observable: viewModel.autoCheckForUpdates,
            observer: viewModel.toggleAutoCheckForUpdates
        )
        .disposed(by: disposeBag)
    }

    private func applyPresentationState(_ state: UpdatePresentationState, animated: Bool) {
        switch state {
        case .idle:
            newVersionButton.title = Strings.AutoUpdate.checkForUpdates
            newVersionButton.action = #selector(checkForUpdates)
            newVersionButton.isEnabled = true
            newVersionButton.bezelColor = nil

        case .checking:
            newVersionButton.title = Strings.AutoUpdate.fetchingReleases
            newVersionButton.isEnabled = false
            newVersionButton.bezelColor = nil

        case .available(_, let details):
            newVersionButton.title = details?.lastDownloadError != nil
                ? Strings.AutoUpdate.retryDownload
                : Strings.AutoUpdate.downloadUpdate
            newVersionButton.action = #selector(downloadUpdate)
            newVersionButton.isEnabled = true
            newVersionButton.bezelColor = .controlAccentColor

        case .downloading(let version, let progress, _):
            newVersionButton.isEnabled = false
            newVersionButton.bezelColor = nil
            switch progress.phase {
            case .connecting, .downloading:
                newVersionButton.title = Strings.AutoUpdate.downloading(version)
            case .verifying:
                newVersionButton.title = Strings.AutoUpdate.verifying
            case .installing:
                newVersionButton.title = Strings.AutoUpdate.installing
            }

        case .readyToInstall:
            newVersionButton.title = Strings.AutoUpdate.restartAndUpdate
            newVersionButton.action = #selector(installReadyUpdate)
            newVersionButton.isEnabled = true
            newVersionButton.bezelColor = MarginTheme.pomodoroGreen
        }

        updateProgressBanner.update(state: state, animated: animated)
        setBannerRevealed(state.isVisible, animated: animated)
    }

    private func setBannerRevealed(_ revealed: Bool, animated: Bool) {
        guard let progressDisclosureHeight else { return }
        let wasRevealed = isBannerRevealed
        isBannerRevealed = revealed

        let targetHeight: CGFloat
        if revealed {
            progressDisclosureContainer.isHidden = false
            updateProgressBanner.layoutSubtreeIfNeeded()
            let bannerHeight = ceil(updateProgressBanner.fittingSize.height)
            targetHeight = bannerHeight > 0 ? bannerHeight + 12 : 0
        } else {
            targetHeight = 0
        }

        let startHeight = progressDisclosureHeight.constant
        let startAlpha = progressDisclosureContainer.alphaValue
        let targetAlpha: CGFloat = revealed ? 1 : 0

        let shouldAnimate = animated
            && isViewLoaded
            && (wasRevealed != revealed || abs(targetHeight - startHeight) > 0.5)
            && MarginMotion.canAnimate(in: view)

        guard shouldAnimate else {
            disclosureRunner.cancel("update.disclosure")
            progressDisclosureHeight.constant = targetHeight
            progressDisclosureContainer.alphaValue = targetAlpha
            progressDisclosureContainer.isHidden = !revealed
            return
        }

        disclosureRunner.run(
            "update.disclosure",
            timing: MarginMotion.disclosure,
            update: { [weak self] t in
                guard let self else { return }
                self.progressDisclosureHeight?.constant = MarginMotion.lerp(startHeight, targetHeight, t)
                self.progressDisclosureContainer.alphaValue = MarginMotion.lerp(startAlpha, targetAlpha, t)
                self.view.needsLayout = true
            },
            completion: { [weak self] in
                guard let self, !self.isBannerRevealed else { return }
                self.progressDisclosureContainer.isHidden = true
            }
        )
    }

    @objc private func checkForUpdates() {
        autoUpdater.checkRelease(userInitiated: true)
    }

    @objc private func downloadUpdate() {
        autoUpdater.downloadUpdate()
    }

    @objc private func installReadyUpdate() {
        autoUpdater.installReadyUpdate()
    }

    @objc private func showWhatsNew() {
        onShowWhatsNew?()
    }

    @objc private func showLicenses() {
        let alert = NSAlert()
        alert.messageText = Strings.About.licensesAlertTitle
        alert.informativeText = [
            Strings.About.licensesAlertMessage,
            Strings.About.calendrCredit(String(BuildConfig.date.suffix(4))),
            Strings.About.tokenMonitorCredit
        ].joined(separator: "\n")
        alert.alertStyle = .informational
        alert.addButton(withTitle: Strings.About.close)

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 260))
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 260))
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.string = Self.loadLicensesText()
        textView.setAccessibilityLabel(Strings.About.licensesTextLabel)
        textView.setAccessibilityIdentifier("about.licensesTextView")

        scrollView.documentView = textView
        alert.accessoryView = scrollView

        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }

    private static func loadLicensesText() -> String {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
            Bundle.main.url(forResource: "LICENSE", withExtension: nil),
            Bundle.main.url(forResource: "LICENSE", withExtension: "txt")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let contents = try? String(contentsOf: url, encoding: .utf8),
               !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return contents
            }
        }
        return mitAttributionsText
    }

    private static let mitAttributionsText = """
    1. Calendr
    Copyright (c) 2021 Carlos César Neves Enumo (https://github.com/pakerwreah/Calendr)

    2. Token Monitor
    Copyright (c) 2026 Javis

    MIT License

    Permission is hereby granted, free of charge, to any person obtaining a copy \
    of this software and associated documentation files (the "Software"), to deal \
    in the Software without restriction, including without limitation the rights \
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
    copies of the Software, and to permit persons to whom the Software is \
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all \
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
    SOFTWARE.
    """

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
