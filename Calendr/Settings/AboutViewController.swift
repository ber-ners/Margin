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
    private let newVersionButton: NSButton
    private let autoCheckForUpdatesCheckbox: Checkbox
    private let autoUpdater: AutoUpdating
    private let viewModel: SettingsViewModel

    private let disposeBag = DisposeBag()

    init(autoUpdater: AutoUpdating, settingsViewModel: SettingsViewModel) {

        self.autoUpdater = autoUpdater
        self.viewModel = settingsViewModel

        licensesButton = NSButton()
        licensesButton.title = Strings.About.licensesButton
        licensesButton.bezelStyle = .accessoryBarAction
        licensesButton.setContentHuggingPriority(.required, for: .horizontal)
        licensesButton.setAccessibilityLabel(Strings.About.licensesLabel)
        licensesButton.setAccessibilityHelp(Strings.About.licensesHelp)
        licensesButton.setAccessibilityIdentifier("about.licensesButton")

        newVersionButton = NSButton()
        newVersionButton.setContentHuggingPriority(.required, for: .horizontal)
        newVersionButton.setAccessibilityIdentifier("about.checkForUpdatesButton")

        autoCheckForUpdatesCheckbox = Checkbox(title: Strings.AutoUpdate.checkAutomatically)
        autoCheckForUpdatesCheckbox.setContentHuggingPriority(.required, for: .horizontal)
        autoCheckForUpdatesCheckbox.setAccessibilityIdentifier("about.autoUpdateCheckbox")

        super.init(nibName: nil, bundle: nil)

        licensesButton.target = self
        licensesButton.action = #selector(showLicenses)

        newVersionButton.target = self
        newVersionButton.refusesFirstResponder = true
        newVersionButton.bezelStyle = .rounded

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

        let updates = NSStackView(views: [autoCheckForUpdatesCheckbox, .spacer, newVersionButton])
            .with(alignment: .centerY)
        let credits = NSStackView(views: [licensesButton, .spacer]).with(alignment: .centerY)
        installSections([makeCard(product), makeCard(updates), credits])
    }

    private func setUpBindings() {

        autoUpdater.status.observe(on: MainScheduler.instance).bind { [weak self] status in
            guard let self else { return }
            switch status {
            case .initial:
                newVersionButton.title = Strings.AutoUpdate.checkForUpdates
                newVersionButton.action = #selector(checkForUpdates)
                newVersionButton.isEnabled = true

            case .fetching:
                newVersionButton.isEnabled = false
                newVersionButton.title = Strings.AutoUpdate.fetchingReleases

            case .downloading(let version):
                newVersionButton.isEnabled = false
                newVersionButton.title = Strings.AutoUpdate.downloading(version)

            case .newVersion(let version):
                newVersionButton.title = Strings.AutoUpdate.newVersion(version)
                newVersionButton.action = #selector(installUpdates)
                newVersionButton.isEnabled = true
            }
        }
        .disposed(by: disposeBag)

        bind(
            control: autoCheckForUpdatesCheckbox,
            observable: viewModel.autoCheckForUpdates,
            observer: viewModel.toggleAutoCheckForUpdates
        )
        .disposed(by: disposeBag)
    }

    @objc private func checkForUpdates() {
        autoUpdater.checkRelease(userInitiated: true)
    }

    @objc private func installUpdates() {
        autoUpdater.downloadAndInstall()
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
