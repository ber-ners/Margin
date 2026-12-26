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
    private let agentChatCoordinator: AgentChatCoordinator?
    private let preferencesStore: AgentPreferencesStore
    private let modelCacheStore: AgentModelCacheStore

    // Built-in AI Assistant controls
    private let cliSectionLabel = Label(text: Strings.AgentChat.settingsCLIStatus)
    private let rescanCLIsButton: NSButton
    private let cliHealthStack = NSStackView()
    private let defaultProviderLabel = Label(text: Strings.AgentChat.pickerAgent)
    private let defaultProviderDropdown = Dropdown()
    private let defaultModelLabel = Label(text: Strings.AgentChat.pickerModel)
    private let defaultModelDropdown = Dropdown()
    private let permissionPolicyLabel = Label(text: Strings.AgentChat.settingsPermissionPolicy)
    private let permissionPolicyDropdown = Dropdown()
    private let limitModeLabel = Label(text: Strings.AgentChat.settingsLimitPolicy)
    private let limitModeDropdown = Dropdown()
    private let fallbacksLabel = Label(text: Strings.AgentChat.settingsFallbacksLabel)
    private let fallbacksStack = NSStackView()
    private var fallbacksContainer: NSStackView?

    private var builtinPrefs: AgentChatPreferences = AgentChatPreferences()
    private var discoveredHealth: [AgentCLIHealthInfo] = []
    private var currentModelOptions: [AgentModelOption] = []
    private var fallbackOrder: [AgentProviderKind] = AgentProviderKind.allCases
    private var enabledFallbacks: Set<AgentProviderKind> = []
    private var cliHealthTask: Task<Void, Never>?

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

    init(
        viewModel: SettingsViewModel,
        controller: AgentIntegrationControlling? = nil,
        agentChatCoordinator: AgentChatCoordinator? = nil,
        preferencesStore: AgentPreferencesStore = .shared,
        modelCacheStore: AgentModelCacheStore = .shared
    ) {
        self.viewModel = viewModel
        self.controller = controller
        self.agentChatCoordinator = agentChatCoordinator
        self.preferencesStore = preferencesStore
        self.modelCacheStore = modelCacheStore
        rescanCLIsButton = NSButton(title: Strings.AgentChat.rescanCLIs, target: nil, action: nil)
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

    deinit {
        cliHealthTask?.cancel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installSections([
            makeSection(title: Strings.AgentChat.settingsBuiltinSection, content: builtinAssistantContent),
            makeSection(title: Strings.Settings.Agent.localIpc, content: serviceContent),
            makeSection(title: Strings.Settings.Agent.permissions, content: permissionsContent),
            makeSection(title: Strings.Settings.Agent.authCli, content: authenticationContent),
            makeSection(title: Strings.Settings.Agent.recentOperations, content: operationsContent)
        ])
        configureAccessibility()
        reloadBuiltinAssistantState(triggerAsyncProbe: true)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        reloadBuiltinAssistantState(triggerAsyncProbe: true)
    }

    // MARK: - Content

    private lazy var builtinAssistantContent: NSView = {
        cliSectionLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        cliSectionLabel.textColor = .secondaryLabelColor
        let cliHeaderRow = makeSettingRow([cliSectionLabel, .spacer, rescanCLIsButton])

        cliHealthStack.orientation = .vertical
        cliHealthStack.alignment = .leading
        cliHealthStack.spacing = 8

        let divider = NSBox()
        divider.boxType = .separator

        for dropdown in [defaultProviderDropdown, defaultModelDropdown, permissionPolicyDropdown, limitModeDropdown] {
            dropdown.isBordered = false
            dropdown.setContentHuggingPriority(.required, for: .horizontal)
        }

        let providerRow = makeSettingRow([defaultProviderLabel, .spacer, defaultProviderDropdown])
        let modelRow = makeSettingRow([defaultModelLabel, .spacer, defaultModelDropdown])
        let permissionRow = makeSettingRow([permissionPolicyLabel, .spacer, permissionPolicyDropdown])
        let limitRow = makeSettingRow([limitModeLabel, .spacer, limitModeDropdown])

        fallbacksLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        fallbacksLabel.textColor = .secondaryLabelColor
        fallbacksStack.orientation = .vertical
        fallbacksStack.alignment = .leading
        fallbacksStack.spacing = 6

        let fbBox = makeFullWidthStack([fallbacksLabel, fallbacksStack], spacing: 6)
        fallbacksContainer = fbBox

        return makeFullWidthStack([
            cliHeaderRow,
            cliHealthStack,
            divider,
            providerRow,
            modelRow,
            permissionRow,
            limitRow,
            fbBox
        ], spacing: 10)
    }()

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
        for button in [rescanCLIsButton, applyButton, copyTokenButton, copyAuthCommandButton,
                       regenerateTokenButton, installCLIButton, copyCLIPathButton, undoButton] {
            button.bezelStyle = .rounded
            button.controlSize = .small
            button.target = self
        }
        rescanCLIsButton.action = #selector(rescanBuiltinCLIs)
        applyButton.action = #selector(applyPort)
        copyTokenButton.action = #selector(copyToken)
        copyAuthCommandButton.action = #selector(copyAuthCommand)
        regenerateTokenButton.action = #selector(regenerateToken)
        installCLIButton.action = #selector(installCLI)
        copyCLIPathButton.action = #selector(copyCLIPath)
        undoButton.action = #selector(undoLastOperation)

        defaultProviderDropdown.addItems(withTitles: AgentProviderKind.allCases.map(\.displayName))
        defaultProviderDropdown.target = self
        defaultProviderDropdown.action = #selector(defaultProviderChanged)

        defaultModelDropdown.target = self
        defaultModelDropdown.action = #selector(defaultModelChanged)

        permissionPolicyDropdown.addItems(withTitles: [
            Strings.AgentChat.permissionAuto,
            Strings.AgentChat.permissionAsk
        ])
        permissionPolicyDropdown.target = self
        permissionPolicyDropdown.action = #selector(permissionPolicyChanged)

        limitModeDropdown.addItems(withTitles: AgentLimitMode.allCases.map(\.displayTitle))
        limitModeDropdown.target = self
        limitModeDropdown.action = #selector(limitModeChanged)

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
        rescanCLIsButton.setAccessibilityIdentifier("settings.agent.builtin.rescan")
        cliHealthStack.setAccessibilityIdentifier("settings.agent.builtin.cliHealth")
        defaultProviderDropdown.setAccessibilityIdentifier("settings.agent.builtin.defaultProvider")
        defaultModelDropdown.setAccessibilityIdentifier("settings.agent.builtin.defaultModel")
        permissionPolicyDropdown.setAccessibilityIdentifier("settings.agent.builtin.permissionPolicy")
        limitModeDropdown.setAccessibilityIdentifier("settings.agent.builtin.limitMode")
        fallbacksStack.setAccessibilityIdentifier("settings.agent.builtin.fallbacks")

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

    // MARK: - Built-in AI Assistant

    private func reloadBuiltinAssistantState(triggerAsyncProbe: Bool) {
        builtinPrefs = preferencesStore.load()

        let parsedSpecs = builtinPrefs.limitFallbacks.compactMap(AgentFallbackSpec.parse)
        let parsedProviders = parsedSpecs.map(\.provider)
        var ordered: [AgentProviderKind] = []
        for p in parsedProviders where !ordered.contains(p) {
            ordered.append(p)
        }
        for p in AgentProviderKind.allCases where !ordered.contains(p) {
            ordered.append(p)
        }
        fallbackOrder = ordered
        enabledFallbacks = Set(parsedProviders)

        let activeProvider = builtinPrefs.defaultProvider
            ?? agentChatCoordinator?.selectedProvider
            ?? .claude
        if let idx = AgentProviderKind.allCases.firstIndex(of: activeProvider) {
            defaultProviderDropdown.selectItem(at: idx)
        }
        refreshModelDropdown(for: activeProvider)

        permissionPolicyDropdown.selectItem(at: builtinPrefs.askBeforeAct ? 1 : 0)
        if let modeIdx = AgentLimitMode.allCases.firstIndex(of: builtinPrefs.limitMode) {
            limitModeDropdown.selectItem(at: modeIdx)
        }
        renderFallbackOrder()

        if discoveredHealth.isEmpty {
            discoveredHealth = AgentCLIDiscovery.inspectCLIHealthSync()
            renderCLIHealthRows()
        }

        guard triggerAsyncProbe else { return }
        startCLIHealthProbe()
    }

    private func startCLIHealthProbe() {
        cliHealthTask?.cancel()
        cliHealthTask = Task { [weak self] in
            let health = await AgentCLIDiscovery.inspectCLIHealth()
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.discoveredHealth = health
                self.renderCLIHealthRows()
                let activeProvider = self.selectedDefaultProvider()
                self.refreshModelDropdown(for: activeProvider)
            }
        }
    }

    private func selectedDefaultProvider() -> AgentProviderKind {
        let idx = defaultProviderDropdown.indexOfSelectedItem
        return AgentProviderKind.allCases[safe: idx] ?? .claude
    }

    private func availableModels(for provider: AgentProviderKind) -> [AgentModelOption] {
        if let live = agentChatCoordinator?.discoveredCLIs.first(where: { $0.kind == provider })?.models,
           !live.isEmpty {
            return live
        }
        let fast = AgentCLIDiscovery.discoverFastSync(cacheStore: modelCacheStore)
        if let found = fast.first(where: { $0.kind == provider })?.models, !found.isEmpty {
            return found
        }
        return provider.defaultModels
    }

    private func refreshModelDropdown(for provider: AgentProviderKind) {
        let models = availableModels(for: provider)
        currentModelOptions = models
        defaultModelDropdown.removeAllItems()
        defaultModelDropdown.addItems(withTitles: models.map(\.name))
        let savedModelID = builtinPrefs.savedTune(for: provider).model
        if let idx = models.firstIndex(where: { $0.id == savedModelID }) {
            defaultModelDropdown.selectItem(at: idx)
        } else if !models.isEmpty {
            defaultModelDropdown.selectItem(at: 0)
        }
    }

    private func renderCLIHealthRows() {
        cliHealthStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, info) in discoveredHealth.enumerated() {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.cornerRadius = 4
            dot.size(equalTo: 8)
            let statusText: String
            if !info.isInstalled {
                dot.layer?.backgroundColor = NSColor.tertiaryLabelColor.cgColor
                statusText = Strings.AgentChat.settingsCLINotInstalled
            } else if info.isSignedIn == false {
                dot.layer?.backgroundColor = NSColor.systemOrange.cgColor
                statusText = Strings.AgentChat.pickerNotSignedIn
            } else {
                dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
                statusText = Strings.AgentChat.settingsCLIReady
            }

            let nameLabel = Label(text: info.kind.displayName, font: .systemFont(ofSize: 12.5, weight: .semibold))
            var titleViews: [NSView] = [dot, nameLabel]
            if let ver = info.version, !ver.isEmpty {
                let versionLabel = Label(text: ver)
                versionLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
                versionLabel.textColor = .secondaryLabelColor
                titleViews.append(versionLabel)
            }
            let titleLine = NSStackView(views: titleViews)
                .with(alignment: .centerY)
                .with(spacing: 6)

            let pathLabel = Label(text: info.executablePath ?? Strings.AgentChat.settingsCLINotInstalled)
            pathLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
            pathLabel.textColor = .tertiaryLabelColor
            pathLabel.lineBreakMode = .byTruncatingMiddle
            pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let leftColumn = NSStackView(views: [titleLine, pathLabel])
                .with(orientation: .vertical)
                .with(alignment: .leading)
                .with(spacing: 2)
            leftColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let badgeLabel = Label(text: statusText)
            badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
            badgeLabel.textColor = !info.isInstalled
                ? .tertiaryLabelColor
                : (info.isSignedIn == false ? .systemOrange : .secondaryLabelColor)

            var rowViews: [NSView] = [leftColumn, .spacer, badgeLabel]
            if info.isInstalled, info.kind.loginCommand != nil {
                let signInButton = NSButton(title: Strings.AgentChat.signInAction, target: self, action: #selector(launchCLILogin(_:)))
                signInButton.bezelStyle = .rounded
                signInButton.controlSize = .mini
                signInButton.tag = index
                rowViews.append(signInButton)
            }
            let row = makeSettingRow(rowViews, spacing: 8)
            row.setAccessibilityIdentifier("settings.agent.builtin.cli.\(info.kind.rawValue)")
            cliHealthStack.addArrangedSubview(row)
        }
        stretchArrangedSubviews(in: cliHealthStack)
    }

    private func renderFallbackOrder() {
        fallbacksStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, provider) in fallbackOrder.enumerated() {
            let checkbox = Checkbox(title: provider.displayName)
            checkbox.state = enabledFallbacks.contains(provider) ? .on : .off
            checkbox.tag = index
            checkbox.target = self
            checkbox.action = #selector(toggleFallbackProvider(_:))

            let upButton = NSButton(title: "↑", target: self, action: #selector(moveFallbackUp(_:)))
            upButton.bezelStyle = .rounded
            upButton.controlSize = .mini
            upButton.tag = index
            upButton.isEnabled = index > 0

            let downButton = NSButton(title: "↓", target: self, action: #selector(moveFallbackDown(_:)))
            downButton.bezelStyle = .rounded
            downButton.controlSize = .mini
            downButton.tag = index
            downButton.isEnabled = index < fallbackOrder.count - 1

            let row = makeSettingRow([checkbox, .spacer, upButton, downButton], spacing: 6)
            fallbacksStack.addArrangedSubview(row)
        }
        stretchArrangedSubviews(in: fallbacksStack)
        fallbacksContainer?.isHidden = (builtinPrefs.limitMode != .switchFallback)
    }

    private func persistBuiltinPreferences() {
        let specs: [String] = fallbackOrder.compactMap { provider in
            guard enabledFallbacks.contains(provider) else { return nil }
            let tune = builtinPrefs.savedTune(for: provider)
            return AgentFallbackSpec(provider: provider, model: tune.model, effort: tune.effort).serialized
        }
        builtinPrefs.limitFallbacks = specs
        preferencesStore.save(builtinPrefs)
        agentChatCoordinator?.applySettingsPreferences(builtinPrefs)
    }

    @objc private func rescanBuiltinCLIs() {
        agentChatCoordinator?.refreshInstalledCLIs(forceRefresh: true)
        startCLIHealthProbe()
    }

    @objc private func launchCLILogin(_ sender: NSButton) {
        guard let info = discoveredHealth[safe: sender.tag] else { return }
        Task {
            _ = await AgentCLIDiscovery.launchLogin(for: info.kind)
        }
    }

    @objc private func defaultProviderChanged() {
        let provider = selectedDefaultProvider()
        builtinPrefs.defaultProvider = provider
        refreshModelDropdown(for: provider)
        persistBuiltinPreferences()
    }

    @objc private func defaultModelChanged() {
        let provider = selectedDefaultProvider()
        let idx = defaultModelDropdown.indexOfSelectedItem
        guard let model = currentModelOptions[safe: idx] else { return }
        var tune = builtinPrefs.savedTune(for: provider)
        tune.model = model.id
        if !tune.effort.isEmpty && !model.efforts.contains(tune.effort) {
            tune.effort = ""
        }
        builtinPrefs.lastTuneByProvider[provider.rawValue] = tune
        persistBuiltinPreferences()
    }

    @objc private func permissionPolicyChanged() {
        builtinPrefs.askBeforeAct = (permissionPolicyDropdown.indexOfSelectedItem == 1)
        persistBuiltinPreferences()
    }

    @objc private func limitModeChanged() {
        let idx = limitModeDropdown.indexOfSelectedItem
        guard let mode = AgentLimitMode.allCases[safe: idx] else { return }
        builtinPrefs.limitMode = mode
        if mode == .switchFallback && enabledFallbacks.isEmpty {
            let current = selectedDefaultProvider()
            enabledFallbacks = Set(AgentProviderKind.allCases.filter { $0 != current })
        }
        renderFallbackOrder()
        persistBuiltinPreferences()
    }

    @objc private func toggleFallbackProvider(_ sender: NSButton) {
        guard let provider = fallbackOrder[safe: sender.tag] else { return }
        if sender.state == .on {
            enabledFallbacks.insert(provider)
        } else {
            enabledFallbacks.remove(provider)
        }
        persistBuiltinPreferences()
    }

    @objc private func moveFallbackUp(_ sender: NSButton) {
        let idx = sender.tag
        guard idx > 0, idx < fallbackOrder.count else { return }
        fallbackOrder.swapAt(idx, idx - 1)
        renderFallbackOrder()
        persistBuiltinPreferences()
    }

    @objc private func moveFallbackDown(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0, idx + 1 < fallbackOrder.count else { return }
        fallbackOrder.swapAt(idx, idx + 1)
        renderFallbackOrder()
        persistBuiltinPreferences()
    }
}
