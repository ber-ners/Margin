//
//  AboutViewController.swift
//  Calendr
//
//  Created by Paker on 18/02/2021.
//

import Cocoa
import RxSwift

class AboutViewController: NSViewController, SettingsUI {

    private let quitButton: NSButton
    private let licensesButton: NSButton
    private let linkView: NSTextView
    private let newVersionButton: NSButton
    private let autoCheckForUpdatesCheckbox: Checkbox
    private let launchServices: LaunchServiceProviding
    private let autoUpdater: AutoUpdating
    private let viewModel: SettingsViewModel

    private let disposeBag = DisposeBag()

    init(autoUpdater: AutoUpdating, launchServices: LaunchServiceProviding, settingsViewModel: SettingsViewModel) {

        self.autoUpdater = autoUpdater
        self.launchServices = launchServices
        self.viewModel = settingsViewModel

        linkView = NSTextView()
        linkView.string = "https://github.com/ber-ners/Margin"
        linkView.backgroundColor = .clear
        linkView.linkTextAttributes?[.underlineColor] = NSColor.clear
        linkView.isAutomaticLinkDetectionEnabled = true
        linkView.checkTextInDocument(nil)
        linkView.isEditable = false
        linkView.alignment = .center
        linkView.height(equalTo: 15)
        linkView.setAccessibilityLabel("Margin · GitHub")
        linkView.setAccessibilityIdentifier("about.calendrLink")

        licensesButton = NSButton()
        licensesButton.title = Strings.About.licensesButton
        licensesButton.bezelStyle = .accessoryBarAction
        licensesButton.setAccessibilityLabel(Strings.About.licensesLabel)
        licensesButton.setAccessibilityHelp(Strings.About.licensesHelp)
        licensesButton.setAccessibilityIdentifier("about.licensesButton")

        newVersionButton = NSButton()
        newVersionButton.setAccessibilityIdentifier("about.checkForUpdatesButton")

        autoCheckForUpdatesCheckbox = Checkbox(title: Strings.AutoUpdate.checkAutomatically)
        autoCheckForUpdatesCheckbox.setContentHuggingPriority(.required, for: .horizontal)
        autoCheckForUpdatesCheckbox.setAccessibilityIdentifier("about.autoUpdateCheckbox")

        quitButton = NSButton()
        quitButton.setAccessibilityIdentifier("about.quitButton")

        super.init(nibName: nil, bundle: nil)

        licensesButton.target = self
        licensesButton.action = #selector(showLicenses)

        quitButton.title = Strings.quit
        quitButton.target = self
        quitButton.action = #selector(terminate)
        quitButton.refusesFirstResponder = true

        newVersionButton.target = self
        newVersionButton.refusesFirstResponder = true
        newVersionButton.bezelStyle = .accessoryBarAction

        setUpBindings()
    }

    @objc func terminate() {
        launchServices.terminate()
    }

    override func viewDidLoad() {

        super.viewDidLoad()

        var appVersion = BuildConfig.appVersion

        if BuildConfig.buildNumber != "1" {
            appVersion.append(" (\(BuildConfig.buildNumber))")
        }

        let titleLabel = Label(text: "Margin", font: .systemFont(ofSize: 18, weight: .bold), align: .center)
        titleLabel.setAccessibilityIdentifier("about.appTitle")

        let subtitleLabel = Label(
            text: Strings.About.subtitle,
            font: .systemFont(ofSize: 12),
            color: .secondaryLabelColor,
            align: .center
        )
        subtitleLabel.setAccessibilityIdentifier("about.appSubtitle")

        let calendrCreditLabel = Label(
            text: Strings.About.calendrCredit(String(BuildConfig.date.suffix(4))),
            font: .systemFont(ofSize: 11.5),
            color: .secondaryLabelColor,
            align: .center
        )
        calendrCreditLabel.setAccessibilityIdentifier("about.calendrCredit")

        let tokenMonitorCreditLabel = Label(
            text: Strings.About.tokenMonitorCredit,
            font: .systemFont(ofSize: 11.5),
            color: .secondaryLabelColor,
            align: .center
        )
        tokenMonitorCreditLabel.setAccessibilityIdentifier("about.tokenMonitorCredit")

        let stackView = NSStackView(views: [
            titleLabel,
            subtitleLabel,
            .spacer(height: 2),
            Label(text: appVersion, font: .systemFont(ofSize: 13), align: .center),
            Label(text: "\(BuildConfig.date) - \(BuildConfig.time)", color: .secondaryLabelColor, align: .center),
            .spacer(height: 6),
            calendrCreditLabel,
            linkView,
            tokenMonitorCreditLabel,
            .spacer(height: 4),
            licensesButton,
            .spacer(height: Constants.sectionSpacing),
            newVersionButton,
            .spacer(height: 0),
            autoCheckForUpdatesCheckbox,
            .spacer(height: Constants.sectionSpacing),
            quitButton
        ])
        .with(insets: .init(vertical: Constants.sectionSpacing))
        .with(orientation: .vertical)
        .with(alignment: .centerX)

        view.addSubview(stackView)

        stackView.edges(equalTo: view)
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
        alert.informativeText = Strings.About.licensesAlertMessage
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
