//
//  AgentIntegrationSettingsViewController.swift
//  Calendr
//
//  Created for Margin Agent Integration (Phase 1).
//  Public macOS APIs only.
//

import Cocoa
import RxSwift

enum AgentServerStatus: Equatable, Sendable {
    case stopped
    case listening(port: Int)
    case failed(String)
}

struct AgentSettingsOperationItem: Equatable, Identifiable, Sendable {
    let id: UUID
    let method: String
    let summary: String
    let createdAt: Date
    let isUndone: Bool
}

/// Decoupled settings-facing surface. The runtime controller conforms to this
/// protocol so the settings UI does not depend on the agent integration module.
protocol AgentIntegrationControlling: AnyObject {
    var serverStatus: Observable<AgentServerStatus> { get }
    var recentOperations: Observable<[AgentSettingsOperationItem]> { get }
    func currentToken() -> String?
    func regenerateToken() -> String?
    func cliExecutablePath() -> String
    func installCLISymlink(to directoryURL: URL) throws -> URL
    func undoLastOperation(expectedID: UUID) throws
}

final class AgentIntegrationSettingsViewController: NSViewController, SettingsUI {

    private static var defaultPort: Int { AgentIntegrationPolicy.defaultPortForBuild }
    private static let validPortRange = 1024...65535

    private let disposeBag = DisposeBag()
    private let viewModel: SettingsViewModel
    private let controller: AgentIntegrationControlling?

    private let enabledCheckbox = Checkbox(title: Strings.Settings.Agent.enable)
    private let statusLabel = Label(text: Strings.Settings.Agent.statusStopped)
    private let portLabel = Label(text: Strings.Settings.Agent.port)
    private let portField = NSTextField()
    private let applyButton: NSButton
    private let invalidPortLabel = Label(text: Strings.Settings.Agent.invalidPort)

    private let accessModeLabel = Label(text: Strings.Settings.Agent.accessMode)
    private let accessModeDropdown = Dropdown()
    private let allowDeleteCheckbox = Checkbox(title: Strings.Settings.Agent.allowDelete)
    private let securityHintLabel = Label(text: Strings.Settings.Agent.securityHint)

    private let tokenLabel = Label(text: Strings.Settings.Agent.tokenMissing)
    private let copyTokenButton: NSButton
    private let copyAuthCommandButton: NSButton
    private let regenerateTokenButton: NSButton
    private let cliPathLabel = Label(text: Strings.Settings.Agent.cliUnavailable)
    private let installCLIButton: NSButton
    private let copyCLIPathButton: NSButton

    private let operationsStack = NSStackView()
    private let emptyOperationsLabel = Label(text: Strings.Settings.Agent.noOperations)
    private let undoButton: NSButton
    private var displayedOperationID: UUID?
    private var integrationEnabled = false

    init(viewModel: SettingsViewModel, controller: AgentIntegrationControlling? = nil) {
        self.viewModel = viewModel
        self.controller = controller
        applyButton = NSButton(title: Strings.Settings.Agent.apply, target: nil, action: nil)
        copyTokenButton = NSButton(title: Strings.Settings.Agent.copyToken, target: nil, action: nil)
        copyAuthCommandButton = NSButton(title: Strings.Settings.Agent.copyAuthCommand, target: nil, action: nil)
        regenerateTokenButton = NSButton(title: Strings.Settings.Agent.regenerateToken, target: nil, action: nil)
        installCLIButton = NSButton(title: Strings.Settings.Agent.installCli, target: nil, action: nil)
        copyCLIPathButton = NSButton(title: Strings.Settings.Agent.copyCliPath, target: nil, action: nil)
        undoButton = NSButton(title: Strings.Settings.Agent.undoLast, target: nil, action: nil)
        super.init(nibName: nil, bundle: nil)
        title = Strings.Settings.Tab.agentIntegration
        configureControls()
        setUpBindings()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installSections([
            makeSection(title: Strings.Settings.Agent.localIpc, content: serviceContent),
            makeSection(title: Strings.Settings.Agent.permissions, content: permissionsContent),
            makeSection(title: Strings.Settings.Agent.authCli, content: authenticationContent),
            makeSection(title: Strings.Settings.Agent.recentOperations, content: operationsContent)
        ])
        configureAccessibility()
    }

    // MARK: - Content

    private lazy var serviceContent: NSView = {
        let statusRow = makeSettingRow([
            statusLabel,
            .spacer,
            invalidPortLabel
        ])
        let portRow = makeSettingRow([
            portLabel,
            .spacer,
            portField,
            applyButton
        ])
        portField.width(equalTo: 80)
        invalidPortLabel.isHidden = true

        return NSStackView(views: [enabledCheckbox, statusRow, portRow])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 12)
    }()

    private lazy var permissionsContent: NSView = {
        accessModeDropdown.isBordered = false
        accessModeDropdown.setContentHuggingPriority(.required, for: .horizontal)
        let accessRow = makeSettingRow([accessModeLabel, .spacer, accessModeDropdown])
        securityHintLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        securityHintLabel.textColor = .secondaryLabelColor
        securityHintLabel.preferredMaxLayoutWidth = 620
        securityHintLabel.lineBreakMode = .byWordWrapping
        securityHintLabel.setContentHuggingPriority(.defaultLow, for: .vertical)

        return NSStackView(views: [accessRow, allowDeleteCheckbox, securityHintLabel])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 12)
    }()

    private lazy var authenticationContent: NSView = {
        tokenLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        cliPathLabel.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        cliPathLabel.textColor = .secondaryLabelColor
        cliPathLabel.lineBreakMode = .byTruncatingMiddle

        let tokenRow = makeSettingRow([
            tokenLabel,
            .spacer,
            copyTokenButton,
            copyAuthCommandButton,
            regenerateTokenButton
        ])
        let cliRow = makeSettingRow([
            cliPathLabel,
            .spacer,
            installCLIButton,
            copyCLIPathButton
        ])
        cliPathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        return NSStackView(views: [tokenRow, cliRow])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 12)
    }()

    private lazy var operationsContent: NSView = {
        operationsStack.orientation = .vertical
        operationsStack.alignment = .leading
        operationsStack.spacing = 8
        emptyOperationsLabel.textColor = .secondaryLabelColor

        return NSStackView(views: [operationsStack, emptyOperationsLabel, undoButton])
            .with(orientation: .vertical)
            .with(alignment: .leading)
            .with(spacing: 12)
    }()

    private func configureControls() {
        for button in [applyButton, copyTokenButton, copyAuthCommandButton, regenerateTokenButton,
                       installCLIButton, copyCLIPathButton, undoButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
        }
        applyButton.action = #selector(applyPort)
        copyTokenButton.action = #selector(copyToken)
        copyAuthCommandButton.action = #selector(copyAuthCommand)
        regenerateTokenButton.action = #selector(regenerateToken)
        installCLIButton.action = #selector(installCLI)
        copyCLIPathButton.action = #selector(copyCLIPath)
        undoButton.action = #selector(undoLastOperation)

        portField.font = .systemFont(ofSize: NSFont.systemFontSize)
        portField.stringValue = String(Self.defaultPort)
        portField.alignment = .right
        portField.bezelStyle = .roundedBezel
        portField.controlSize = .small

        accessModeDropdown.addItems(withTitles: [
            Strings.Settings.Agent.accessReadOnly,
            Strings.Settings.Agent.accessReadWrite
        ])
    }

    private func configureAccessibility() {
        enabledCheckbox.setAccessibilityIdentifier("settings.agent.enabled")
        statusLabel.setAccessibilityIdentifier("settings.agent.status")
        portField.setAccessibilityLabel(Strings.Settings.Agent.port)
        portField.setAccessibilityIdentifier("settings.agent.port")
        applyButton.setAccessibilityIdentifier("settings.agent.port.apply")
        invalidPortLabel.setAccessibilityIdentifier("settings.agent.port.invalid")

        accessModeDropdown.setAccessibilityLabel(Strings.Settings.Agent.accessMode)
        accessModeDropdown.setAccessibilityIdentifier("settings.agent.accessMode")
        allowDeleteCheckbox.setAccessibilityIdentifier("settings.agent.allowDelete")
        securityHintLabel.setAccessibilityIdentifier("settings.agent.securityHint")

        tokenLabel.setAccessibilityIdentifier("settings.agent.token")
        copyTokenButton.setAccessibilityIdentifier("settings.agent.copyToken")
        copyAuthCommandButton.setAccessibilityIdentifier("settings.agent.copyAuthCommand")
        regenerateTokenButton.setAccessibilityIdentifier("settings.agent.regenerateToken")
        cliPathLabel.setAccessibilityIdentifier("settings.agent.cliPath")
        installCLIButton.setAccessibilityIdentifier("settings.agent.installCLI")
        copyCLIPathButton.setAccessibilityIdentifier("settings.agent.copyCLIPath")

        operationsStack.setAccessibilityIdentifier("settings.agent.operations")
        emptyOperationsLabel.setAccessibilityIdentifier("settings.agent.operations.empty")
        undoButton.setAccessibilityIdentifier("settings.agent.undoLast")
    }

    // MARK: - Bindings

    private func setUpBindings() {
        bind(
            control: enabledCheckbox,
            observable: viewModel.agentIntegrationEnabled,
            observer: viewModel.toggleAgentIntegrationEnabled
        )
        .disposed(by: disposeBag)

        bind(
            control: allowDeleteCheckbox,
            observable: viewModel.agentIntegrationAllowDelete,
            observer: viewModel.toggleAgentIntegrationAllowDelete
        )
        .disposed(by: disposeBag)

        let accessControl = accessModeDropdown.rx.controlProperty(
            getter: \.indexOfSelectedItem,
            setter: { $0.selectItem(at: $1) }
        )
        accessControl.skip(1)
            .compactMap { ["readOnly", "readWrite"][safe: $0] }
            .bind(to: viewModel.agentIntegrationAccessModeObserver)
            .disposed(by: disposeBag)
        viewModel.agentIntegrationAccessMode
            .compactMap { ["readOnly", "readWrite"].firstIndex(of: $0) }
            .bind(to: accessControl)
            .disposed(by: disposeBag)

        viewModel.agentIntegrationPort
            .map(String.init)
            .bind(to: portField.rx.text)
            .disposed(by: disposeBag)

        let canWrite = Observable
            .combineLatest(viewModel.agentIntegrationEnabled, viewModel.agentIntegrationAccessMode)
            .map { $0 && $1 == "readWrite" }
            .share(replay: 1)
        canWrite
            .bind(to: allowDeleteCheckbox.rx.isEnabled)
            .disposed(by: disposeBag)
        canWrite
            .filter { !$0 }
            .map { _ in false }
            .bind(to: viewModel.toggleAgentIntegrationAllowDelete)
            .disposed(by: disposeBag)

        let controls: [NSControl] = [
            portField, applyButton, accessModeDropdown,
            regenerateTokenButton, installCLIButton
        ]
        viewModel.agentIntegrationEnabled
            .bind { [weak self] enabled in
                self?.integrationEnabled = enabled
                for control in controls { control.isEnabled = enabled }
                self?.refreshToken()
                self?.refreshCLIPath()
            }
            .disposed(by: disposeBag)

        let status = controller?.serverStatus ?? .just(.stopped)
        status
            .bind { [weak self] state in
                self?.statusLabel.stringValue = Self.statusText(state)
                // First enable creates the token asynchronously after the preference changes.
                self?.refreshToken()
            }
            .disposed(by: disposeBag)

        let operations = (controller?.recentOperations ?? .just([]))
            .map { Array($0.prefix(5)) }
            .share(replay: 1)
        operations
            .bind { [weak self] items in self?.renderOperations(items) }
            .disposed(by: disposeBag)
        Observable.combineLatest(canWrite, operations.startWith([]))
            .map { allowed, items in allowed && items.first?.isUndone == false }
            .bind(to: undoButton.rx.isEnabled)
            .disposed(by: disposeBag)
    }

    private static func statusText(_ status: AgentServerStatus) -> String {
        switch status {
        case .stopped:
            return Strings.Settings.Agent.statusStopped
        case let .listening(port):
            return Strings.Settings.Agent.statusListening(port)
        case let .failed(message):
            return Strings.Settings.Agent.statusError(message)
        }
    }

    private func renderOperations(_ items: [AgentSettingsOperationItem]) {
        let views = items.map { item -> NSView in
            let method = Label(text: item.method)
            method.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
            let summary = Label(text: item.summary)
            summary.textColor = .secondaryLabelColor
            summary.lineBreakMode = .byTruncatingTail
            let row = makeSettingRow([method, summary, .spacer])
            if item.isUndone {
                let badge = Label(text: Strings.Settings.Agent.undone)
                badge.textColor = .tertiaryLabelColor
                row.addArrangedSubview(badge)
            }
            row.setAccessibilityIdentifier("settings.agent.operation.\(item.id.uuidString)")
            return row
        }
        operationsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach(operationsStack.addArrangedSubview)
        emptyOperationsLabel.isHidden = !items.isEmpty
        operationsStack.isHidden = items.isEmpty
        displayedOperationID = items.first?.id
    }

    private func refreshToken() {
        let hasToken = controller?.currentToken() != nil
        tokenLabel.stringValue = hasToken ? Strings.Settings.Agent.tokenMasked : Strings.Settings.Agent.tokenMissing
        copyTokenButton.isEnabled = hasToken && integrationEnabled
        copyAuthCommandButton.isEnabled = copyTokenButton.isEnabled
    }

    private func refreshCLIPath() {
        let path = controller?.cliExecutablePath() ?? ""
        cliPathLabel.stringValue = path.isEmpty ? Strings.Settings.Agent.cliUnavailable : path
        copyCLIPathButton.isEnabled = !path.isEmpty && integrationEnabled
    }

    // MARK: - Actions

    @objc private func applyPort() {
        let value = portField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = Int(value), Self.validPortRange.contains(port) else {
            invalidPortLabel.isHidden = false
            portField.stringValue = String(viewModel.currentAgentIntegrationPort)
            return
        }
        invalidPortLabel.isHidden = true
        viewModel.agentIntegrationPortObserver.onNext(port)
    }

    @objc private func copyToken() {
        guard let token = controller?.currentToken() else { return }
        copyToPasteboard(token)
    }

    @objc private func copyAuthCommand() {
        guard let token = controller?.currentToken() else { return }
        let port = viewModel.currentAgentIntegrationPort
        copyToPasteboard("marginctl auth set --port \(port) --token '\(token)'")
    }

    @objc private func regenerateToken() {
        let alert = NSAlert()
        alert.messageText = Strings.Settings.Agent.regenerateToken
        alert.informativeText = Strings.Settings.Agent.regenerateConfirm
        alert.alertStyle = .warning
        alert.addButton(withTitle: Strings.commonOk)
        alert.addButton(withTitle: Strings.AccessRequired.cancel)

        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            if self?.controller?.regenerateToken() != nil {
                self?.refreshToken()
            }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(alert.runModal())
        }
    }

    @objc private func installCLI() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true)
        panel.prompt = Strings.Settings.Agent.installCli
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            do {
                _ = try self.controller?.installCLISymlink(to: url)
                self.refreshCLIPath()
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func copyCLIPath() {
        let path = controller?.cliExecutablePath() ?? ""
        guard !path.isEmpty else { return }
        copyToPasteboard(path)
    }

    @objc private func undoLastOperation() {
        guard let displayedOperationID else { return }
        do {
            try controller?.undoLastOperation(expectedID: displayedOperationID)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}
