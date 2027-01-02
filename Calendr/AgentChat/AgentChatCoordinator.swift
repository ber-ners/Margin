//
//  AgentChatCoordinator.swift
//  Calendr
//
//  MainActor state coordinator for Margin's built-in local CLI AI assistant.
//  Owns session lifecycle, streaming throttle, sleep-aware stuck detection,
//  mid-turn session recovery, seamless brain switching with handoff, and
//  rate-limit / auth recovery prompts.
//  Public macOS APIs only.
//

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AgentChatCoordinator {

    // MARK: - Observable UI State

    private(set) var discoveredCLIs: [DiscoveredAgentCLI] = []
    private(set) var discoveredSkills: [AgentSlashCommandItem] = []
    private(set) var mentionableEntities: [AgentMentionEntity] = []
    private(set) var isDiscovering = false
    private(set) var conversations: [AgentConversationMeta] = []
    private(set) var activeConversationID: String = ""
    private(set) var items: [ChatMessageItem] = []
    private(set) var hasOlderMessages = false
    private(set) var inputHistory: [String] = []

    private(set) var selectedProvider: AgentProviderKind = .claude
    private(set) var selectedModel: String = ""
    private(set) var selectedEffort: String = ""
    private(set) var askBeforeAct: Bool = false
    private(set) var limitMode: AgentLimitMode = .wait
    private(set) var limitFallbacks: [String] = []
    private(set) var activeLimitWaitDueAt: Date? {
        didSet { syncIdleDriverTimer() }
    }

    private(set) var phase: AgentTurnPhase = .idle {
        didSet {
            if phase != oldValue {
                syncWatchdogForPhase()
                syncIdleDriverTimer()
            }
        }
    }
    private(set) var statusBanner: String?
    private(set) var activeStepSummary: String?
    private(set) var turnStartedAt: Date?
    private(set) var activePlanSteps: [AgentPlanStep] = []
    private(set) var isStuck = false
    private(set) var authRequiredProvider: AgentProviderKind?
    private(set) var rateLimitFallbackProvider: AgentProviderKind?
    private(set) var pendingSwitchBanner: String?
    private(set) var quotaByProvider: [AgentProviderKind: AgentProviderQuota] = [:]
    private(set) var isFetchingQuota = false
    struct ComposerContextHandoff: Equatable, Sendable {
        let id: UUID
        let entity: AgentMentionEntity
        let slash: AgentComposerSlashSelection?
        let draftText: String?
    }

    /// When set (e.g. "Edit & Resend"), the composer adopts this draft text and clears the request.
    var composerDraftInjection: (id: UUID, text: String)?
    /// When set from Workspace (e.g. right-click task -> "Ask Margin AI"), the composer attaches
    /// the entity chip and focuses the text input.
    var composerContextHandoff: ComposerContextHandoff?
    /// Preserved across sidebar collapse/unmount cycles so toggling the AI panel never loses active chips.
    var composerSelectedSlash: AgentComposerSlashSelection?
    var composerSelectedContexts: [AgentContextReference] = []
    private(set) var isPanelVisible = false

    var hasActiveDriver: Bool { activeDriver != nil }

    var availableModels: [AgentModelOption] {
        models(for: selectedProvider)
    }

    var availableEfforts: [String] {
        efforts(for: selectedProvider, model: selectedModel)
    }

    func models(for provider: AgentProviderKind) -> [AgentModelOption] {
        discoveredCLIs.first(where: { $0.kind == provider })?.models ?? provider.defaultModels
    }

    func efforts(for provider: AgentProviderKind, model: String) -> [String] {
        models(for: provider).first(where: { $0.id == model })?.efforts ?? []
    }

    var pendingSwitchTarget: (provider: AgentProviderKind, model: String, effort: String)? {
        guard let pending = pendingSwitchAfterTurn else { return nil }
        return (pending.provider, pending.model, pending.effort)
    }

    var isBusy: Bool {
        phase == .warming || phase == .running || phase == .asking
    }

    var hasInstalledCLIs: Bool {
        !discoveredCLIs.isEmpty
    }

    // MARK: - Internal Runtime

    /// Thread-safe box holding cancellable background tasks and workspace observers so
    /// `deinit` can tear everything down safely without touching `@MainActor` state.
    private final class CoordinatorCleanupBox: @unchecked Sendable {
        enum TaskKey: Hashable {
            case watchdog, idleDriver, deltaFlush, draftSave, conversationsSave
            case driverEvent, rateLimit, quotaFetch
        }

        private let lock = NSLock()
        private var tasks: [TaskKey: Task<Void, Never>] = [:]
        private var bootTask: Task<Bool, Never>?
        private var wakeObserver: NSObjectProtocol?

        func setTask(_ key: TaskKey, _ task: Task<Void, Never>?) {
            let old = lock.withLock { () -> Task<Void, Never>? in
                let prev = tasks[key]
                tasks[key] = task
                return prev
            }
            old?.cancel()
        }

        func clearTask(_ key: TaskKey, cancel: Bool) {
            let old = lock.withLock { tasks.removeValue(forKey: key) }
            if cancel { old?.cancel() }
        }

        func hasTask(_ key: TaskKey) -> Bool {
            lock.withLock { tasks[key] != nil }
        }

        func setBootTask(_ task: Task<Bool, Never>?) {
            let old = lock.withLock { () -> Task<Bool, Never>? in
                let prev = bootTask
                bootTask = task
                return prev
            }
            old?.cancel()
        }

        func clearBootTask(cancel: Bool) {
            let old = lock.withLock { () -> Task<Bool, Never>? in
                let prev = bootTask
                bootTask = nil
                return prev
            }
            if cancel { old?.cancel() }
        }

        func setWakeObserver(_ observer: NSObjectProtocol?) {
            let old = lock.withLock { () -> NSObjectProtocol? in
                let prev = wakeObserver
                wakeObserver = observer
                return prev
            }
            if let old {
                NSWorkspace.shared.notificationCenter.removeObserver(old)
            }
        }

        var hasWakeObserver: Bool {
            lock.withLock { wakeObserver != nil }
        }

        func cleanupAll() {
            let (allTasks, boot, observer) = lock.withLock { () -> ([Task<Void, Never>], Task<Bool, Never>?, NSObjectProtocol?) in
                let t = Array(tasks.values)
                tasks.removeAll()
                let b = bootTask
                bootTask = nil
                let o = wakeObserver
                wakeObserver = nil
                return (t, b, o)
            }
            for task in allTasks { task.cancel() }
            boot?.cancel()
            if let observer {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
        }
    }

    private let store: AgentTranscriptStore
    private let toolBridge: MarginToolBridge
    private let pidRegistry: AgentPidRegistry
    private let preferencesStore: AgentPreferencesStore
    private let modelCacheStore: AgentModelCacheStore
    private let quotaService: AgentQuotaService
    private let limitOrchestrator: AgentLimitOrchestrator
    @ObservationIgnored private let cleanupBox = CoordinatorCleanupBox()
    @ObservationIgnored private var preferences: AgentChatPreferences

    @ObservationIgnored private var activeDriver: (any AgentDriver)?
    @ObservationIgnored private var driverGeneration = 0
    @ObservationIgnored private var conversationTransitionGeneration = 0
    @ObservationIgnored private var turnGeneration = 0
    @ObservationIgnored private var bootGeneration = 0
    @ObservationIgnored private var isBootingDriver = false
    @ObservationIgnored private var isHandlingRateLimit = false
    @ObservationIgnored private var activeNativeSessionID: String?
    @ObservationIgnored private var dirtyStreamedItemID: String?
    @ObservationIgnored private var dirtyToolItemID: String?
    @ObservationIgnored private var turnGenUIItemID: String?
    @ObservationIgnored private var turnPlanPreviewItemID: String?

    @ObservationIgnored private var pendingLead: String = ""
    private(set) var queuedMessages: [String] = [] {
        didSet { syncIdleDriverTimer() }
    }
    @ObservationIgnored private var queuedDisplayLabels: [String] = []
    @ObservationIgnored private var inFlightMessage: String = ""
    @ObservationIgnored private var lastTimeAnchorSentAt: Date?
    @ObservationIgnored private var thinkingStartedAt: Date?
    @ObservationIgnored private var recoveryAttemptedThisTurn = false
    @ObservationIgnored private var lastRateLimitReset: Date?

    @ObservationIgnored private var pendingRetuneAfterTurn = false
    private var pendingSwitchAfterTurn: (provider: AgentProviderKind, model: String, effort: String, autoContinue: Bool)?

    // Streaming delta batching (40ms window to keep 120Hz UI smooth).
    @ObservationIgnored private var bufferedDeltaText = ""
    @ObservationIgnored private var bufferedDeltaKey: Int?
    @ObservationIgnored private var bufferedDeltaProvider: AgentProviderKind?
    @ObservationIgnored private var bufferedDeltaIsThinking = false
    @ObservationIgnored private var pendingDrafts: [String: AgentDraftPayload?] = [:]
    @ObservationIgnored private var lastQuotaRefreshAt: Date = .distantPast
    @ObservationIgnored private var lastMetaUpdatedAtBump: Date = .distantPast

    // Sleep-aware stuck watchdog (active only while phase == .running for zero idle wakeups).
    @ObservationIgnored private var lastTickAt = Date()
    @ObservationIgnored private var quietSeconds: TimeInterval = 0
    @ObservationIgnored private var holdUntil = Date.distantPast
    private let stuckThresholdSeconds: TimeInterval = 300
    @ObservationIgnored private var hasBootstrapped = false
    @ObservationIgnored private var isDiscoveryInFlight = false

    // Automatic idle teardown for background CLI subprocesses (e.g. `agy acp`, `claude`, `codex`)
    // so unused sessions never keep 100+ MB resident for hours. Resumes transparently via `nativeSessionID`.
    private let idleDriverTimeoutWhileOpen: TimeInterval
    private let idleDriverTimeoutWhileCollapsed: TimeInterval
    private let driverFactory: ((AgentDriverConfig) -> any AgentDriver)?
    @ObservationIgnored private var driverIdleSince: Date?
    @ObservationIgnored private var isDispatchingToDriver = false

    init(
        toolBridge: MarginToolBridge,
        store: AgentTranscriptStore = AgentTranscriptStore(),
        pidRegistry: AgentPidRegistry = .shared,
        preferencesStore: AgentPreferencesStore = .shared,
        modelCacheStore: AgentModelCacheStore = .shared,
        quotaService: AgentQuotaService = AgentQuotaService(),
        limitOrchestrator: AgentLimitOrchestrator? = nil,
        idleDriverTimeoutWhileOpen: TimeInterval = 600,
        idleDriverTimeoutWhileCollapsed: TimeInterval = 180,
        driverFactory: ((AgentDriverConfig) -> any AgentDriver)? = nil
    ) {
        self.toolBridge = toolBridge
        self.store = store
        self.pidRegistry = pidRegistry
        self.preferencesStore = preferencesStore
        self.modelCacheStore = modelCacheStore
        self.quotaService = quotaService
        self.limitOrchestrator = limitOrchestrator ?? AgentLimitOrchestrator()
        self.idleDriverTimeoutWhileOpen = idleDriverTimeoutWhileOpen
        self.idleDriverTimeoutWhileCollapsed = idleDriverTimeoutWhileCollapsed
        self.driverFactory = driverFactory
        self.preferences = preferencesStore.load()
        self.askBeforeAct = preferences.askBeforeAct
        self.limitMode = preferences.limitMode
        self.limitFallbacks = preferences.limitFallbacks

        self.discoveredCLIs = AgentCLIDiscovery.discoverFastSync(cacheStore: modelCacheStore)
        self.inputHistory = store.loadInputHistory()
        loadInitialState()
        if !discoveredCLIs.contains(where: { $0.kind == selectedProvider }) {
            let fallbackProvider = preferences.defaultProvider.flatMap { pref in
                discoveredCLIs.first(where: { $0.kind == pref })?.kind
            } ?? discoveredCLIs.first?.kind
            if let fallbackProvider {
                selectedProvider = fallbackProvider
                let saved = preferences.savedTune(for: fallbackProvider)
                selectedModel = saved.model
                selectedEffort = saved.effort
                normalizeSelectionForCurrentModels()
                updateActiveConversationMeta()
            }
        } else {
            normalizeSelectionForCurrentModels()
        }
        installWakeObserver()
        self.limitOrchestrator.onResumeDue = { [weak self] convID in
            self?.handleLimitResumeDue(conversationID: convID)
        }
        self.toolBridge.onActionIntercepted = { [weak self] card in
            self?.appendMarginActionCard(card)
        }
        self.toolBridge.onGenUIIntercepted = { [weak self] blocks in
            self?.appendOrUpdateTurnGenUI(blocks)
        }
        self.limitOrchestrator.restorePendingTimers()
        activeLimitWaitDueAt = self.limitOrchestrator.activeWait(for: activeConversationID)?.dueAt
    }

    deinit {
        cleanupBox.cleanupAll()
    }

    // MARK: - Guarded Observable Setters (prevent no-op SwiftUI invalidations)

    private func setPhase(_ next: AgentTurnPhase) {
        guard phase != next else { return }
        phase = next
    }

    private func setStatusBanner(_ next: String?) {
        guard statusBanner != next else { return }
        statusBanner = next
    }

    private func setActiveStepSummary(_ next: String?) {
        guard activeStepSummary != next else { return }
        activeStepSummary = next
    }

    private func setTurnStartedAt(_ next: Date?) {
        guard turnStartedAt != next else { return }
        turnStartedAt = next
    }

    private func setActivePlanSteps(_ next: [AgentPlanStep]) {
        guard activePlanSteps != next else { return }
        activePlanSteps = next
    }

    private func setIsStuck(_ next: Bool) {
        guard isStuck != next else { return }
        isStuck = next
    }

    private func setIsDiscovering(_ next: Bool) {
        guard isDiscovering != next else { return }
        isDiscovering = next
    }

    private func setAuthRequiredProvider(_ next: AgentProviderKind?) {
        guard authRequiredProvider != next else { return }
        authRequiredProvider = next
    }

    private func setRateLimitFallbackProvider(_ next: AgentProviderKind?) {
        guard rateLimitFallbackProvider != next else { return }
        rateLimitFallbackProvider = next
    }

    private func setPendingSwitchBanner(_ next: String?) {
        guard pendingSwitchBanner != next else { return }
        pendingSwitchBanner = next
    }

    private func setActiveLimitWaitDueAt(_ next: Date?) {
        guard activeLimitWaitDueAt != next else { return }
        activeLimitWaitDueAt = next
    }

    private func setIsFetchingQuota(_ next: Bool) {
        guard isFetchingQuota != next else { return }
        isFetchingQuota = next
    }

    private func setHasOlderMessages(_ next: Bool) {
        guard hasOlderMessages != next else { return }
        hasOlderMessages = next
    }

    private func cancelPendingBoot() {
        bootGeneration += 1
        cleanupBox.clearBootTask(cancel: true)
        isBootingDriver = false
    }

    private func cancelPendingRateLimit() {
        cleanupBox.clearTask(.rateLimit, cancel: true)
        isHandlingRateLimit = false
    }

    // MARK: - Lifecycle

    func bootstrapIfNeeded() {
        if !hasBootstrapped {
            hasBootstrapped = true
            refreshSkillsInBackground()
            refreshInstalledCLIs(forceRefresh: false)
            return
        }
        if !isDiscoveryInFlight && !isDiscovering && discoveredCLIs.isEmpty {
            refreshInstalledCLIs(forceRefresh: false)
        }
    }

    private func refreshSkillsInBackground() {
        Task.detached(priority: .utility) { [weak self] in
            let skills = AgentSkillDiscovery.discoverSkills()
            await MainActor.run { [weak self] in
                guard let self, self.discoveredSkills != skills else { return }
                self.discoveredSkills = skills
            }
        }
    }

    func refreshInstalledCLIs(forceRefresh: Bool = true) {
        if !forceRefresh && isDiscoveryInFlight { return }
        if forceRefresh {
            refreshSkillsInBackground()
        }
        isDiscoveryInFlight = true
        // Only drive the toolbar/picker spinning animation for explicit user rescans
        // or when no CLIs are known yet; silent startup enrichment must not burn
        // main-thread animation frames while CLIs are already populated from fast sync.
        if forceRefresh || discoveredCLIs.isEmpty {
            setIsDiscovering(true)
        }
        let cache = modelCacheStore
        Task { [weak self] in
            let found = await AgentCLIDiscovery.discoverInstalled(
                cacheStore: cache,
                forceRefresh: forceRefresh
            )
            await MainActor.run {
                guard let self else { return }
                self.isDiscoveryInFlight = false
                if self.discoveredCLIs != found {
                    self.discoveredCLIs = found
                }
                self.setIsDiscovering(false)
                if !found.contains(where: { $0.kind == self.selectedProvider }),
                   let first = self.preferences.defaultProvider.flatMap({ pref in
                       found.first(where: { $0.kind == pref })
                   }) ?? found.first {
                    self.selectedProvider = first.kind
                    let saved = self.preferences.savedTune(for: first.kind)
                    self.selectedModel = saved.model
                    self.selectedEffort = saved.effort
                }
                self.normalizeSelectionForCurrentModels()
                self.updateActiveConversationMeta(bumpUpdatedAt: false, immediateSave: false)
            }
        }
    }

    func setAskBeforeAct(_ enabled: Bool) {
        guard askBeforeAct != enabled else { return }
        askBeforeAct = enabled
        preferences.askBeforeAct = enabled
        preferencesStore.save(preferences)
        guard activeDriver != nil else { return }
        if isBusy {
            pendingRetuneAfterTurn = true
        } else {
            Task { await teardownDriver() }
        }
    }

    func applySettingsPreferences(_ updated: AgentChatPreferences) {
        let previousAskBeforeAct = askBeforeAct
        preferences = updated
        askBeforeAct = updated.askBeforeAct
        limitMode = updated.limitMode
        limitFallbacks = updated.limitFallbacks
        preferencesStore.save(updated)
        if updated.limitMode == .stop {
            cancelLimitWait()
        }
        let askPolicyChanged = (previousAskBeforeAct != updated.askBeforeAct)
        if isBusy {
            if askPolicyChanged, activeDriver != nil {
                pendingRetuneAfterTurn = true
            }
            return
        }
        var needsTeardown = askPolicyChanged
        if let preferred = updated.defaultProvider,
           discoveredCLIs.contains(where: { $0.kind == preferred }) {
            let tune = updated.savedTune(for: preferred)
            let providerChanged = selectedProvider != preferred
            if providerChanged || selectedModel != tune.model || selectedEffort != tune.effort {
                selectedProvider = preferred
                selectedModel = tune.model
                selectedEffort = tune.effort
                if providerChanged {
                    activeNativeSessionID = nil
                }
                normalizeSelectionForCurrentModels()
                updateActiveConversationMeta()
                needsTeardown = true
            }
        }
        if needsTeardown, activeDriver != nil {
            detachAndCloseDriverInBackground()
        }
    }

    func cancelLimitWait() {
        cancelPendingRateLimit()
        limitOrchestrator.clearWait(for: activeConversationID)
        setActiveLimitWaitDueAt(nil)
    }

    private func handleLimitResumeDue(conversationID: String) {
        guard conversationID == activeConversationID, !isBusy else { return }
        setActiveLimitWaitDueAt(nil)
        setRateLimitFallbackProvider(nil)
        appendNote(Strings.AgentChat.limitAutoResumed)
        sendMessage(Strings.AgentChat.continueAfterSwitchPrompt(selectedProvider.displayName))
    }

    func savedTune(for provider: AgentProviderKind) -> AgentSavedTune {
        preferences.savedTune(for: provider)
    }

    func setPanelVisible(_ visible: Bool) {
        guard isPanelVisible != visible else { return }
        isPanelVisible = visible
        syncIdleDriverTimer()
    }

    func shutdownSync() {
        cancelPendingBoot()
        cancelPendingRateLimit()
        turnGeneration += 1
        driverIdleSince = nil
        cleanupBox.cleanupAll()
        for (convID, draft) in pendingDrafts {
            store.saveDraft(draft, conversationID: convID)
        }
        pendingDrafts.removeAll()
        limitOrchestrator.stopAll()
        flushAndPersistStreamedItem()
        finalizeRunningToolSteps(as: isBusy ? .failed : .completed)
        if let last = items.last {
            store.appendItem(last, conversationID: activeConversationID)
        }
        store.saveConversations(conversations)
        store.flush()
        toolBridge.stop()
        pidRegistry.killAllSync()
    }

    // MARK: - Drafts, History & Pagination

    func loadDraftForActiveConversation() -> String {
        loadDraftPayloadForActiveConversation()?.text ?? ""
    }

    func loadDraftPayloadForActiveConversation() -> AgentDraftPayload? {
        guard !activeConversationID.isEmpty else { return nil }
        if let pending = pendingDrafts[activeConversationID] {
            return pending
        }
        return store.loadDraft(conversationID: activeConversationID)
    }

    func saveDraftForActiveConversation(_ text: String, attachments: [ChatAttachmentMeta] = []) {
        guard !activeConversationID.isEmpty else { return }
        let convID = activeConversationID
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: AgentDraftPayload? = (trimmed.isEmpty && attachments.isEmpty)
            ? nil
            : AgentDraftPayload(text: text, attachments: attachments)
        pendingDrafts[convID] = payload
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.store.saveDraft(payload, conversationID: convID)
            self.pendingDrafts.removeValue(forKey: convID)
        }
        cleanupBox.setTask(.draftSave, task)
    }

    func removePendingAttachmentFile(path: String) {
        store.removeAttachmentFile(path: path)
    }

    func attachImageData(_ data: Data, suggestedName: String? = nil) -> ChatAttachmentMeta? {
        guard !activeConversationID.isEmpty else { return nil }
        let trimmedName = suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fileName: String
        let payload: Data
        if let rep = NSBitmapImageRep(data: data),
           let png = rep.representation(using: .png, properties: [:]) {
            let base = trimmedName.isEmpty ? "Image" : (trimmedName as NSString).deletingPathExtension
            fileName = "\(base).png"
            payload = png
        } else {
            fileName = trimmedName.isEmpty ? "Image.png" : trimmedName
            payload = data
        }
        return saveRawAttachment(data: payload, name: fileName).first
    }

    func attachFromURLs(_ urls: [URL]) -> [ChatAttachmentMeta] {
        guard !activeConversationID.isEmpty else { return [] }
        var added: [ChatAttachmentMeta] = []
        var skippedLarge = false
        for url in urls {
            do {
                let meta = try store.storeAttachment(fileURL: url, conversationID: activeConversationID)
                added.append(meta)
            } catch AgentAttachmentError.fileTooLarge {
                skippedLarge = true
            } catch {
                continue
            }
        }
        if skippedLarge {
            appendNote(Strings.AgentChat.attachmentTooLarge)
        }
        return added
    }

    func attachFromPasteboard(_ pasteboard: NSPasteboard) -> [ChatAttachmentMeta] {
        guard !activeConversationID.isEmpty else { return [] }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return attachFromURLs(urls)
        }

        // Convert clipboard screenshots (PNG / JPEG / TIFF) to compact PNG/JPEG files for local CLIs.
        if let png = pasteboard.data(forType: .png) {
            return saveRawAttachment(data: png, name: "Screenshot.png")
        }
        if let jpeg = pasteboard.data(forType: NSPasteboard.PasteboardType("public.jpeg")) {
            return saveRawAttachment(data: jpeg, name: "Image.jpg")
        }
        if let tiff = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return saveRawAttachment(data: png, name: "Screenshot.png")
        }
        if let pdf = pasteboard.data(forType: .pdf) {
            return saveRawAttachment(data: pdf, name: "Document.pdf")
        }
        return []
    }

    private func saveRawAttachment(data: Data, name: String) -> [ChatAttachmentMeta] {
        do {
            let meta = try store.storeAttachment(data: data, originalName: name, conversationID: activeConversationID)
            return [meta]
        } catch AgentAttachmentError.fileTooLarge {
            appendNote(Strings.AgentChat.attachmentTooLarge)
            return []
        } catch {
            return []
        }
    }

    func loadOlderMessages() {
        guard hasOlderMessages, !activeConversationID.isEmpty else { return }
        store.flush()
        let page = store.loadOlderItems(
            conversationID: activeConversationID,
            alreadyLoadedFromEnd: items.count,
            limit: 60
        )
        if !page.items.isEmpty {
            items.insert(contentsOf: page.items, at: 0)
        }
        hasOlderMessages = page.hasMoreOlder
    }

    func queuedDisplayLabel(at index: Int) -> String {
        if queuedDisplayLabels.indices.contains(index) {
            return queuedDisplayLabels[index]
        }
        return queuedMessages.indices.contains(index) ? queuedMessages[index] : ""
    }

    func removeQueuedMessage(at index: Int) {
        guard queuedMessages.indices.contains(index) else { return }
        queuedMessages.remove(at: index)
        if queuedDisplayLabels.indices.contains(index) {
            queuedDisplayLabels.remove(at: index)
        }
    }

    private func enqueueMessage(payload: String, displayLabel: String) {
        queuedMessages.append(payload)
        queuedDisplayLabels.append(displayLabel)
    }

    private func clearQueuedMessages() {
        queuedMessages.removeAll()
        queuedDisplayLabels.removeAll()
    }

    func requestEditAndResend(_ text: String) {
        composerDraftInjection = (UUID(), text)
    }

    func regenerateFrom(assistantItemID: String) {
        guard !isBusy else { return }
        guard let idx = items.firstIndex(where: { $0.id == assistantItemID }) else { return }
        guard let userItem = items[..<idx].last(where: { $0.kind == .user }) else { return }
        let prompt = userItem.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        sendMessage(prompt)
    }

    func resumeAfterAbortedRelaunch() {
        if !cleanupBox.hasWakeObserver {
            installWakeObserver()
        }
        limitOrchestrator.restorePendingTimers()
        setActiveLimitWaitDueAt(limitOrchestrator.activeWait(for: activeConversationID)?.dueAt)
    }

    // MARK: - Margin Native Action & GenUI Cards

    private func appendMarginActionCard(_ card: MarginActionCardData) {
        guard !activeConversationID.isEmpty else { return }
        flushAndPersistStreamedItem()

        // Deduplicate repeated plan.preview calls in the same turn (e.g. schema probes or revisions)
        // by replacing the active pending preview card in place.
        if card.kind == .planPreview {
            if let existingID = turnPlanPreviewItemID,
               let idx = items.firstIndex(where: {
                   $0.id == existingID
                       && $0.kind == .marginAction
                       && $0.marginActionCard?.kind == .planPreview
                       && $0.marginActionCard?.state == .pending
               }) {
                items[idx].marginActionCard = card
                items[idx].text = card.title
                persistItem(items[idx])
                return
            }
            let item = ChatMessageItem.marginAction(card, provider: selectedProvider)
            turnPlanPreviewItemID = item.id
            items.append(item)
            persistItem(item)
            return
        }

        // When AI applies a plan directly (e.g. after user clicked Option A or replied in text),
        // auto-dismiss any stale pending planPreview cards so old Apply buttons never linger.
        if card.method == "plan.apply" {
            for idx in items.indices where items[idx].kind == .marginAction
                && items[idx].marginActionCard?.kind == .planPreview
                && items[idx].marginActionCard?.state == .pending {
                items[idx].marginActionCard?.state = .dismissed
                persistItem(items[idx])
            }
            turnPlanPreviewItemID = nil
        }

        let item = ChatMessageItem.marginAction(card, provider: selectedProvider)
        items.append(item)
        persistItem(item)
    }

    private func appendOrUpdateTurnGenUI(_ blocks: [AgentGenUIBlock]) {
        guard !activeConversationID.isEmpty, !blocks.isEmpty else { return }
        flushAndPersistStreamedItem()
        if let existingID = turnGenUIItemID,
           let idx = items.firstIndex(where: { $0.id == existingID && $0.kind == .genUI }) {
            items[idx].genUIBlocks = blocks
            persistItem(items[idx])
            return
        }
        let item = ChatMessageItem.genUI(blocks, provider: selectedProvider)
        turnGenUIItemID = item.id
        items.append(item)
        persistItem(item)
    }

    func updateGenUIState(itemID: String, state: AgentGenUIInteractionState) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].genUIState = state.isEmpty ? nil : state
        persistItem(items[idx])
    }

    func addInboxTaskFromGenUI(title: String) -> UUID? {
        do {
            let id = try toolBridge.createInboxTask(title: title)
            refreshMentionableEntities()
            return id
        } catch {
            appendNote(error.localizedDescription)
            return nil
        }
    }

    func refreshMentionableEntities() {
        let fresh = toolBridge.listMentionableEntities()
        if mentionableEntities != fresh {
            mentionableEntities = fresh
        }
    }

    func listNoteTargetsForGenUI() -> [AgentMentionEntity] {
        let fresh = toolBridge.listMentionableEntities()
        if mentionableEntities != fresh {
            mentionableEntities = fresh
        }
        return fresh
    }

    func inspectNoteTargetForGenUI(
        kind: AgentMentionEntityKind,
        id: UUID
    ) -> MarginToolBridge.MarginNoteTargetInspection? {
        toolBridge.inspectNoteTarget(kind: kind, id: id)
    }

    func applyNotePreviewFromGenUI(_ request: AgentNoteApplyRequest) -> AgentGenUINoteOutcome? {
        do {
            let result = try toolBridge.applyNoteUpdate(
                targetKind: request.targetKind,
                targetID: request.targetID,
                newTaskTitle: request.newTaskTitle,
                content: request.content,
                mode: request.mode
            )
            refreshMentionableEntities()
            return AgentGenUINoteOutcome(
                status: .applied,
                mode: request.mode,
                targetKind: result.targetKind,
                targetID: result.targetID.uuidString,
                targetTitle: result.targetTitle,
                operationID: result.operationID,
                savedContent: request.content.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        } catch {
            appendNote(error.localizedDescription)
            return nil
        }
    }

    func undoNoteOperationFromGenUI(operationID: String) -> Bool {
        do {
            try toolBridge.undoOperation(operationID: operationID)
            refreshMentionableEntities()
            return true
        } catch {
            appendNote(error.localizedDescription)
            return false
        }
    }

    func stageWorkspaceEntityInComposer(
        _ entity: AgentMentionEntity,
        slash: AgentComposerSlashSelection? = nil,
        draftText: String? = nil
    ) {
        let ref = AgentContextReference.entity(entity)
        if !composerSelectedContexts.contains(ref) {
            composerSelectedContexts.append(ref)
        }
        if let slash {
            composerSelectedSlash = slash
        }
        composerContextHandoff = ComposerContextHandoff(
            id: UUID(),
            entity: entity,
            slash: slash,
            draftText: draftText
        )
        refreshMentionableEntities()
    }

    func triggerResumeForWorkspaceEntity(_ entity: AgentMentionEntity) {
        refreshMentionableEntities()
        executeBuiltinSlashCommand(
            "resume",
            arguments: "",
            attachments: [],
            contexts: [.entity(entity)]
        )
    }

    func applyMarginPreviewCard(itemID: String, selectedOpIndices: Set<Int>? = nil) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }),
              var card = items[idx].marginActionCard,
              card.kind == .planPreview,
              card.state == .pending,
              let rawJSON = card.rawPlanParamsJSON else { return }
        do {
            let applied = try toolBridge.applyPreviewPlan(
                rawParamsJSON: rawJSON,
                selectedOpIndices: selectedOpIndices
            )
            card.state = .applied
            card.operationID = applied.operationID
            if let selectedOpIndices {
                card.entries = card.entries.filter { entry in
                    let indices = entry.effectiveOpIndices
                    guard !indices.isEmpty else { return true }
                    return indices.contains(where: { selectedOpIndices.contains($0) })
                }
            }
            if turnPlanPreviewItemID == itemID {
                turnPlanPreviewItemID = nil
            }
            items[idx].marginActionCard = card
            items[idx].operationID = applied.operationID
            persistItem(items[idx])
        } catch {
            appendNote(error.localizedDescription)
        }
    }

    func toggleMarginTaskCompletion(taskID: UUID, completed: Bool) {
        do {
            try toolBridge.setTaskCompleted(taskID: taskID, completed: completed)
        } catch {
            appendNote(error.localizedDescription)
        }
    }

    func dismissMarginPreviewCard(itemID: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }),
              var card = items[idx].marginActionCard,
              card.state == .pending else { return }
        card.state = .dismissed
        if turnPlanPreviewItemID == itemID {
            turnPlanPreviewItemID = nil
        }
        items[idx].marginActionCard = card
        persistItem(items[idx])
    }

    func undoMarginActionCard(itemID: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }),
              var card = items[idx].marginActionCard,
              card.state == .applied,
              let opID = card.operationID else { return }
        do {
            try toolBridge.undoOperation(operationID: opID)
            card.state = .undone
            items[idx].marginActionCard = card
            persistItem(items[idx])
        } catch {
            appendNote(error.localizedDescription)
        }
    }

    // MARK: - Conversations

    func createNewConversation() {
        conversationTransitionGeneration += 1
        turnGeneration += 1
        cancelPendingBoot()
        cancelPendingRateLimit()
        let transitionToken = conversationTransitionGeneration
        Task {
            flushAndPersistStreamedItem()
            await teardownDriver()
            guard transitionToken == conversationTransitionGeneration else { return }
            pendingLead = ""
            clearQueuedMessages()
            inFlightMessage = ""
            setAuthRequiredProvider(nil)
            setRateLimitFallbackProvider(nil)
            lastRateLimitReset = nil
            setActiveLimitWaitDueAt(nil)
            setPendingSwitchBanner(nil)
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            setTurnStartedAt(nil)
            setActivePlanSteps([])
            lastTimeAnchorSentAt = nil
            setIsStuck(false)

            let meta = AgentConversationMeta(
                id: UUID().uuidString,
                title: Strings.AgentChat.newConversation,
                provider: selectedProvider,
                model: selectedModel,
                effort: selectedEffort,
                nativeSessionID: nil,
                updatedAt: Date()
            )
            conversations.insert(meta, at: 0)
            activeConversationID = meta.id
            activeNativeSessionID = nil
            turnGenUIItemID = nil
            turnPlanPreviewItemID = nil
            composerSelectedSlash = nil
            composerSelectedContexts = []
            items = []
            setHasOlderMessages(false)
            setPhase(.idle)
            scheduleSaveConversations(immediate: true)
        }
    }

    func selectConversation(id: String) {
        guard id != activeConversationID,
              let meta = conversations.first(where: { $0.id == id }) else { return }
        conversationTransitionGeneration += 1
        turnGeneration += 1
        cancelPendingBoot()
        cancelPendingRateLimit()
        let transitionToken = conversationTransitionGeneration
        Task {
            flushAndPersistStreamedItem()
            store.flush()
            await teardownDriver()
            guard transitionToken == conversationTransitionGeneration else { return }
            activeConversationID = meta.id
            selectedProvider = meta.provider
            selectedModel = meta.model
            selectedEffort = meta.effort
            activeNativeSessionID = meta.nativeSessionID
            turnGenUIItemID = nil
            turnPlanPreviewItemID = nil
            composerSelectedSlash = nil
            composerSelectedContexts = []
            let page = store.loadRecentItems(conversationID: meta.id, limit: 80)
            items = page.items
            setHasOlderMessages(page.hasMoreOlder)
            pendingLead = ""
            clearQueuedMessages()
            inFlightMessage = ""
            setAuthRequiredProvider(nil)
            setRateLimitFallbackProvider(nil)
            lastRateLimitReset = nil
            setActiveLimitWaitDueAt(limitOrchestrator.activeWait(for: meta.id)?.dueAt)
            setPendingSwitchBanner(nil)
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            setTurnStartedAt(nil)
            setActivePlanSteps([])
            lastTimeAnchorSentAt = nil
            setIsStuck(false)
            setPhase(.idle)
        }
    }

    func deleteConversation(id: String) {
        limitOrchestrator.clearWait(for: id)
        pendingDrafts.removeValue(forKey: id)
        if activeConversationID == id {
            // Discard any buffered delta and draft before deleting files so pending flushes cannot recreate files.
            cancelPendingBoot()
            cancelPendingRateLimit()
            cleanupBox.clearTask(.deltaFlush, cancel: true)
            cleanupBox.clearTask(.draftSave, cancel: true)
            bufferedDeltaText = ""
            bufferedDeltaKey = nil
            bufferedDeltaProvider = nil
            dirtyStreamedItemID = nil
            dirtyToolItemID = nil
        }
        conversations.removeAll { $0.id == id }
        store.deleteConversation(id: id)
        scheduleSaveConversations(immediate: true)
        if activeConversationID == id {
            if let first = conversations.first {
                selectConversation(id: first.id)
            } else {
                createNewConversation()
            }
        }
    }

    func renameConversation(id: String, title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].title = String(clean.prefix(60))
        scheduleSaveConversations(immediate: true)
    }

    func togglePinConversation(id: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        conversations.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
        scheduleSaveConversations(immediate: true)
    }

    func clearConversationMessages(id: String) {
        if id == activeConversationID {
            conversationTransitionGeneration += 1
            turnGeneration += 1
            cancelPendingBoot()
            cancelPendingRateLimit()
            let transitionToken = conversationTransitionGeneration
            Task {
                cleanupBox.clearTask(.deltaFlush, cancel: true)
                bufferedDeltaText = ""
                dirtyStreamedItemID = nil
                dirtyToolItemID = nil
                await teardownDriver()
                guard transitionToken == conversationTransitionGeneration else { return }
                items = []
                setHasOlderMessages(false)
                activeNativeSessionID = nil
                turnGenUIItemID = nil
                turnPlanPreviewItemID = nil
                composerSelectedSlash = nil
                composerSelectedContexts = []
                pendingLead = ""
                clearQueuedMessages()
                inFlightMessage = ""
                lastRateLimitReset = nil
                setActivePlanSteps([])
                setActiveStepSummary(nil)
                setTurnStartedAt(nil)
                lastTimeAnchorSentAt = nil
                setIsStuck(false)
                setPhase(.idle)
                store.saveItems([], conversationID: id)
                store.clearConversationArtifacts(id: id)
                if let idx = conversations.firstIndex(where: { $0.id == id }) {
                    conversations[idx].nativeSessionID = nil
                    conversations[idx].lastPreview = ""
                    conversations[idx].updatedAt = Date()
                    scheduleSaveConversations(immediate: true)
                }
            }
        } else {
            store.saveItems([], conversationID: id)
            store.clearConversationArtifacts(id: id)
            if let idx = conversations.firstIndex(where: { $0.id == id }) {
                conversations[idx].nativeSessionID = nil
                conversations[idx].lastPreview = ""
                scheduleSaveConversations(immediate: true)
            }
        }
    }

    // MARK: - Sending & Interactions

    func sendMessage(
        _ rawText: String,
        attachments: [ChatAttachmentMeta] = [],
        slashSelection: AgentComposerSlashSelection? = nil,
        contexts: [AgentContextReference] = []
    ) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)

        if case .builtin(let builtinName) = slashSelection {
            executeBuiltinSlashCommand(
                builtinName,
                arguments: text,
                attachments: attachments,
                contexts: contexts
            )
            return
        }

        if slashSelection == nil,
           let parsed = AgentSlashMatcher.parseLeadingBuiltin(from: text, skills: discoveredSkills) {
            if parsed.command.acceptsArguments || (attachments.isEmpty && contexts.isEmpty) {
                executeBuiltinSlashCommand(
                    parsed.command.name,
                    arguments: parsed.arguments,
                    attachments: attachments,
                    contexts: contexts
                )
                return
            }
        }

        let skillName: String? = {
            if case .skill(let name) = slashSelection { return name }
            return nil
        }()

        dispatchUserMessage(
            text: text,
            visibleBubbleOverride: nil,
            historyEntryOverride: nil,
            attachments: attachments,
            skillName: skillName,
            visibleContexts: contexts,
            payloadContexts: contexts
        )
    }

    private func dispatchUserMessage(
        text: String,
        visibleBubbleOverride: String?,
        historyEntryOverride: String?,
        attachments: [ChatAttachmentMeta],
        skillName: String?,
        visibleContexts: [AgentContextReference],
        payloadContexts: [AgentContextReference]
    ) {
        let cleanSkill = skillName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSkill = cleanSkill?.isEmpty == false
        guard !text.isEmpty || !attachments.isEmpty || hasSkill || !visibleContexts.isEmpty else { return }

        turnGeneration += 1
        cancelPendingRateLimit()
        setActiveLimitWaitDueAt(nil)
        limitOrchestrator.clearWait(for: activeConversationID)
        setAuthRequiredProvider(nil)
        setRateLimitFallbackProvider(nil)
        setStatusBanner(nil)
        setIsStuck(false)
        recoveryAttemptedThisTurn = false
        turnGenUIItemID = nil
        turnPlanPreviewItemID = nil

        let visibleBubbleText: String = visibleBubbleOverride ?? {
            var parts: [String] = []
            if let cleanSkill, !cleanSkill.isEmpty {
                parts.append("/\(cleanSkill)")
            }
            if !visibleContexts.isEmpty {
                parts.append(visibleContexts.map { "@\($0.displayTitle)" }.joined(separator: " "))
            }
            if !text.isEmpty {
                parts.append(text)
            }
            return parts.joined(separator: " ")
        }()

        let userItem = ChatMessageItem.user(visibleBubbleText, attachments: attachments)
        items.append(userItem)
        let historyEntry = historyEntryOverride ?? text
        if !historyEntry.isEmpty {
            recordSentInput(historyEntry)
        }
        store.saveDraft(nil, conversationID: activeConversationID)
        if items.filter({ $0.kind == .user }).count == 1 && !hasOlderMessages {
            let titleSeed = visibleBubbleOverride ?? (text.isEmpty ? (cleanSkill ?? visibleContexts.first?.displayTitle ?? attachments.first?.name ?? Strings.AgentChat.newConversation) : text)
            updateConversationTitle(from: titleSeed)
        }
        persistItem(userItem)

        let skillLead: String = {
            guard let cleanSkill, !cleanSkill.isEmpty else { return "" }
            let prefix = selectedProvider == .codex ? "$" : "/"
            return "\(prefix)\(cleanSkill)"
        }()
        let combinedLead = [skillLead, text].filter { !$0.isEmpty }.joined(separator: " ")
        let contextBlock = toolBridge.snapshotLiveContext(for: payloadContexts)
        let withContext = contextBlock.isEmpty ? combinedLead : (combinedLead.isEmpty ? contextBlock : "\(contextBlock)\n\n\(combinedLead)")
        let cliPayload = Self.composePromptWithAttachments(text: withContext, attachments: attachments)

        let expectedConvID = activeConversationID
        let expectedTransition = conversationTransitionGeneration
        Task {
            guard activeConversationID == expectedConvID,
                  conversationTransitionGeneration == expectedTransition else {
                return
            }
            // If Claude has a pending question card and the user typed directly, treat it as the answer.
            if phase == .asking, let driver = activeDriver {
                if await driver.answerWithFreeText(cliPayload) {
                    return
                }
                // For providers that don't accept free-text answers while awaiting approval (e.g. Codex),
                // queue the message rather than sending `turn/steer` against a blocked approval request.
                enqueueMessage(payload: cliPayload, displayLabel: visibleBubbleText)
                return
            }

            if phase == .warming || isBootingDriver {
                enqueueMessage(payload: cliPayload, displayLabel: visibleBubbleText)
                return
            }

            if phase == .running, selectedProvider == .antigravity || selectedProvider == .codebuddy {
                enqueueMessage(payload: cliPayload, displayLabel: visibleBubbleText)
                return
            }

            await dispatchToDriver(cliPayload)
        }
    }

    func executeBuiltinSlashCommand(
        _ name: String,
        arguments: String = "",
        attachments: [ChatAttachmentMeta] = [],
        contexts: [AgentContextReference] = []
    ) {
        let trimmedArgs = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "clear", "new", "reset":
            createNewConversation()
        case "today", "schedule", "day":
            let merged = Self.mergedContexts([.bucket(.today)], with: contexts)
            dispatchUserMessage(
                text: Strings.AgentChat.slashTodayDesc,
                visibleBubbleOverride: nil,
                historyEntryOverride: nil,
                attachments: attachments,
                skillName: nil,
                visibleContexts: merged,
                payloadContexts: merged
            )
        case "plan", "timeblock":
            let merged = Self.mergedContexts([.bucket(.today), .bucket(.inbox)], with: contexts)
            dispatchUserMessage(
                text: Strings.AgentChat.starterPlanDay,
                visibleBubbleOverride: nil,
                historyEntryOverride: nil,
                attachments: attachments,
                skillName: nil,
                visibleContexts: merged,
                payloadContexts: merged
            )
        case "inbox", "unscheduled", "tasks", "triage":
            let merged = Self.mergedContexts([.bucket(.inbox)], with: contexts)
            dispatchUserMessage(
                text: Strings.AgentChat.starterOrganizeInbox,
                visibleBubbleOverride: nil,
                historyEntryOverride: nil,
                attachments: attachments,
                skillName: nil,
                visibleContexts: merged,
                payloadContexts: merged
            )
        case "summary", "qa", "note", "memo", "save-qa":
            guard hasConversationTurns || hasOlderMessages || !attachments.isEmpty else {
                appendNote(Strings.AgentChat.slashSummaryEmpty)
                return
            }
            let attachedEntities = contexts.compactMap(\.entityValue)
            var bubbleParts: [String] = ["/summary"]
            if !contexts.isEmpty {
                bubbleParts.append(contexts.map { "@\($0.displayTitle)" }.joined(separator: " "))
            }
            if !trimmedArgs.isEmpty {
                bubbleParts.append(trimmedArgs)
            }
            let bubble = bubbleParts.joined(separator: " ")
            let historyEntry = trimmedArgs.isEmpty ? "/summary" : "/summary \(trimmedArgs)"
            let prompt = Self.buildSummaryQAPrompt(
                userInstruction: trimmedArgs,
                attachedEntities: attachedEntities
            )
            let payloadContexts = attachedEntities.isEmpty
                ? Self.mergedContexts(contexts, with: [.bucket(.today), .bucket(.inbox)])
                : contexts
            dispatchUserMessage(
                text: prompt,
                visibleBubbleOverride: bubble,
                historyEntryOverride: historyEntry,
                attachments: attachments,
                skillName: nil,
                visibleContexts: contexts,
                payloadContexts: payloadContexts
            )
        case "resume", "continue", "pickup", "recover":
            let attachedEntities = contexts.compactMap(\.entityValue)
            var bubbleParts: [String] = ["/resume"]
            if !contexts.isEmpty {
                bubbleParts.append(contexts.map { "@\($0.displayTitle)" }.joined(separator: " "))
            }
            if !trimmedArgs.isEmpty {
                bubbleParts.append(trimmedArgs)
            }
            let bubble = bubbleParts.joined(separator: " ")
            let historyEntry = trimmedArgs.isEmpty ? "/resume" : "/resume \(trimmedArgs)"
            let prompt = Self.buildResumePrompt(
                userInstruction: trimmedArgs,
                attachedEntities: attachedEntities
            )
            let payloadContexts = attachedEntities.isEmpty
                ? Self.mergedContexts(contexts, with: [.bucket(.today), .bucket(.inbox)])
                : contexts
            dispatchUserMessage(
                text: prompt,
                visibleBubbleOverride: bubble,
                historyEntryOverride: historyEntry,
                attachments: attachments,
                skillName: nil,
                visibleContexts: contexts,
                payloadContexts: payloadContexts
            )
        case "undo", "revert":
            let outcome = toolBridge.undoLatestOperation()
            appendNote(outcome.summary)
        default:
            break
        }
    }

    nonisolated static func mergedContexts(
        _ primary: [AgentContextReference],
        with secondary: [AgentContextReference]
    ) -> [AgentContextReference] {
        var out: [AgentContextReference] = []
        for ctx in primary + secondary where !out.contains(ctx) {
            out.append(ctx)
        }
        return out
    }

    nonisolated static func buildSummaryQAPrompt(
        userInstruction: String,
        attachedEntities: [AgentMentionEntity] = []
    ) -> String {
        let trimmedInstruction = userInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [
            "[Margin Built-in Command: /summary — Conversation Q&A Notes Preview]",
            "Summarize the conversation above into concise Q&A notes to be saved into the corresponding Margin task (time blocks share their linked task's notes) or calendar event.",
            "Strict rules:",
            "1. Format as clean Q&A pairs (`Q:` / `A:`) in the same language as the conversation above. Group related follow-ups into clear, non-redundant Q&A items rather than mirroring every single turn.",
            "2. Keep every `A` highly concise and distilled (core conclusions, key facts, decisions, or 1–3 short bullet takeaways). NEVER copy-paste long passages, verbose explanations, or original replies verbatim.",
            "3. Target resolution: if an explicit `@task` or `@event` is already attached in `[Margin Live Context]` above, prioritize it as the target unless the user's extra instruction specifies otherwise. Otherwise use `\"$MARGINCTL_BIN\"` (`tasks list --json`, `events list --json`, `blocks list --json`, and `tasks get <id> --json` / `events get <id> --json`) to find the exact matching item and inspect its existing `notes`.",
            "4. PREVIEW ONLY — DO NOT WRITE YET: Do NOT call `tasks update`, `events update`, `tasks create`, `events create`, or `plan apply` in this turn. Instead, emit a single fenced ```margin-ui JSON block with `\"type\":\"note_preview\"` so Margin renders a native one-click Save preview card (with inline editing, target switcher, append/replace safety, and Undo — no second AI turn needed):",
            "   ```margin-ui",
            "   {\"type\":\"note_preview\",\"title\":\"Q&A 备注预览\",\"targetKind\":\"task\",\"targetId\":\"<real uuid or omit if creating new>\",\"targetTitle\":\"<matched or suggested title>\",\"mode\":\"append\",\"content\":\"Q: ...\\nA: ...\",\"candidates\":[{\"kind\":\"task\",\"id\":\"<optional alternative uuid>\",\"title\":\"...\"}]}",
            "   ```",
            "   - Keep prose outside the `margin-ui` block to 1–2 short sentences (do NOT repeat the full Q&A text again outside the card).",
            "   - Always use `\"mode\":\"append\"` by default so existing notes are preserved (only use `\"replace\"` if the user explicitly requested overwriting).",
            "   - If no existing task/event clearly matches, omit `targetId`, provide a concise suggested `targetTitle`, and include up to 4 plausible `candidates` if any exist."
        ]
        if let firstEntity = attachedEntities.first {
            lines.append("Attached target from user: \(firstEntity.kind.rawValue) \"\(firstEntity.title)\" (id: \(firstEntity.id.uuidString)).")
        }
        if !trimmedInstruction.isEmpty {
            lines.append("User extra instruction / target preference: \(trimmedInstruction)")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated static func buildResumePrompt(
        userInstruction: String,
        attachedEntities: [AgentMentionEntity] = []
    ) -> String {
        let trimmedInstruction = userInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [
            "[Margin Built-in Command: /resume — Cross-Day Progress & Context Recovery]",
            "Help the user pick up right where they left off on a Margin task or calendar event.",
            "Strict rules:",
            "1. Target resolution: if an explicit `@task` or `@event` is already attached in `[Margin Live Context]` above, use it directly. Otherwise match the user's extra instruction below via `\"$MARGINCTL_BIN\"` (`tasks list --json`, `events list --json`, `blocks list --json`). If no target was specified, inspect today's unfinished tasks and recent tasks with non-empty `notes` (`tasks list --json`) and pick the clearest in-progress item (or briefly list top 2–3 candidates if ambiguous).",
            "2. Always read the target's full `notes` (including prior `/summary` Q&A takeaways, stop points, links, or open questions) and linked time blocks (`tasks get <id> --include-blocks --json` or `events get <id> --json`) if not already present in `[Margin Live Context]`.",
            "3. Reply concisely in the same language as the user/notes using 3 compact sections (no walls of text):",
            "   - **上次进度 / 核心结论**：distilled state from notes & recent blocks",
            "   - **待解问题 / 卡点**：unresolved questions or missing prerequisites (omit or mark none if clear)",
            "   - **今日建议第一步**：one concrete, immediately actionable next step with a realistic suggested duration",
            "4. READ-ONLY in this turn: do NOT create/update tasks, notes, or time blocks yet. Optionally include a compact fenced ```margin-ui `actions` widget with 2–3 short next-step pills in the user's language (e.g. schedule a 30m/45m focus block today, continue discussing the open question, switch to another task)."
        ]
        if let firstEntity = attachedEntities.first {
            lines.append("Attached target from user: \(firstEntity.kind.rawValue) \"\(firstEntity.title)\" (id: \(firstEntity.id.uuidString)).")
        }
        if !trimmedInstruction.isEmpty {
            lines.append("User target / constraint: \(trimmedInstruction)")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated static func composePromptWithAttachments(text: String, attachments: [ChatAttachmentMeta]) -> String {
        guard !attachments.isEmpty else { return text }
        let lines = attachments.map { att -> String in
            let label = att.kind == "image" ? "Attached image" : (att.kind == "pdf" ? "Attached PDF" : "Attached file")
            return "[\(label): \(att.path)]"
        }
        if text.isEmpty {
            return lines.joined(separator: "\n")
        }
        return text + "\n\n" + lines.joined(separator: "\n")
    }

    func answerAsk(askID: String, reply: AskReply) {
        Task {
            guard let driver = activeDriver else {
                markAskResolved(id: askID)
                return
            }
            let handled = await driver.answer(askID: askID, reply: reply)
            if !handled {
                markAskResolved(id: askID)
            }
        }
    }

    func stopCurrentTurn() {
        turnGeneration += 1
        cancelPendingRateLimit()
        clearQueuedMessages()
        if isBootingDriver || phase == .warming {
            cancelPendingBoot()
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            setTurnStartedAt(nil)
            thinkingStartedAt = nil
            setIsStuck(false)
            finalizeRunningToolSteps(as: .failed)
            setPhase(.idle)
            detachAndCloseDriverInBackground()
            return
        }
        if let driver = activeDriver {
            Task {
                await driver.interrupt()
            }
        } else if isBusy {
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            setTurnStartedAt(nil)
            thinkingStartedAt = nil
            setIsStuck(false)
            finalizeRunningToolSteps(as: .failed)
            setPhase(.idle)
        }
    }

    func forceResetSession() {
        turnGeneration += 1
        cancelPendingBoot()
        cancelPendingRateLimit()
        clearQueuedMessages()
        conversationTransitionGeneration += 1
        let transitionToken = conversationTransitionGeneration
        Task {
            await teardownDriver()
            guard transitionToken == conversationTransitionGeneration else { return }
            finalizeRunningToolSteps(as: .failed)
            setPhase(.idle)
            setStatusBanner(nil)
            setTurnStartedAt(nil)
            setActiveStepSummary(nil)
            thinkingStartedAt = nil
            setActivePlanSteps([])
            lastRateLimitReset = nil
            setIsStuck(false)
            appendNote(Strings.AgentChat.stoppedAndReset)
        }
    }

    func refreshQuotaIfNeeded(force: Bool = false) {
        let now = Date()
        // Honor cooldown even when quotaByProvider is empty so failed CLI probes
        // never spawn probe storms on every panel/window focus.
        let cooldown: TimeInterval = quotaByProvider.isEmpty ? 60 : 180
        if !force, now.timeIntervalSince(lastQuotaRefreshAt) < cooldown {
            return
        }
        guard !cleanupBox.hasTask(.quotaFetch) else { return }
        let clis = discoveredCLIs
        guard !clis.isEmpty else { return }
        let service = quotaService
        setIsFetchingQuota(true)
        lastQuotaRefreshAt = now
        let task = Task { [weak self] in
            var results: [AgentProviderKind: AgentProviderQuota] = [:]
            await withTaskGroup(of: (AgentProviderKind, AgentProviderQuota?).self) { group in
                for cli in clis {
                    group.addTask {
                        let quota = await service.quota(
                            for: cli.kind,
                            executablePath: cli.executablePath,
                            force: force
                        )
                        return (cli.kind, quota)
                    }
                }
                for await (kind, quota) in group {
                    if let quota {
                        results[kind] = quota
                    }
                }
            }
            await MainActor.run {
                guard let self else { return }
                for (kind, quota) in results {
                    if self.quotaByProvider[kind] != quota {
                        self.quotaByProvider[kind] = quota
                    }
                }
                self.setIsFetchingQuota(false)
                self.cleanupBox.clearTask(.quotaFetch, cancel: false)
            }
        }
        cleanupBox.setTask(.quotaFetch, task)
    }

    func triggerLoginForAuthError() {
        triggerLogin(for: authRequiredProvider ?? selectedProvider)
    }

    func triggerLogin(for provider: AgentProviderKind) {
        Task {
            let started = await AgentCLIDiscovery.launchLogin(for: provider)
            if started {
                appendNote(Strings.AgentChat.loginBrowserOpened(provider.displayName))
            } else {
                appendNote(Strings.AgentChat.loginCommandHint(provider.displayName))
            }
        }
    }

    // MARK: - Switching Provider / Model / Effort

    func selectProvider(_ target: AgentProviderKind, model: String? = nil, effort: String? = nil, autoContinue: Bool = false) {
        let saved = preferences.savedTune(for: target)
        let targetModel = model ?? saved.model
        let targetEffort = effort ?? saved.effort

        if target == selectedProvider {
            if pendingSwitchAfterTurn != nil {
                pendingSwitchAfterTurn = nil
                setPendingSwitchBanner(nil)
            }
            selectTune(model: targetModel, effort: targetEffort)
            return
        }

        if isBusy {
            let previousPendingProvider = pendingSwitchAfterTurn?.provider
            pendingSwitchAfterTurn = (target, targetModel, targetEffort, autoContinue)
            setPendingSwitchBanner(Strings.AgentChat.pendingSwitchNote(target.displayName))
            if previousPendingProvider != target {
                appendNote(Strings.AgentChat.pendingSwitchNote(target.displayName))
            }
            return
        }

        performProviderSwitch(to: target, model: targetModel, effort: targetEffort, autoContinue: autoContinue)
    }

    func selectTune(model: String, effort: String) {
        let modelOption = availableModels.first(where: { $0.id == model })
        let supported = modelOption?.efforts ?? []
        var resolvedEffort = supported.contains(effort) ? effort : ""
        // Antigravity (`agy`) requires an explicit effort suffix on multi-tier models
        // (e.g. `gemini-4-neon-high`); pick a valid default when the user chose a model with Auto effort.
        if selectedProvider == .antigravity, !model.isEmpty, !supported.isEmpty, resolvedEffort.isEmpty {
            resolvedEffort = supported.contains("high") ? "high" : (supported.first ?? "")
        }

        selectedModel = model
        selectedEffort = resolvedEffort
        persistSelectedPreferences()
        updateActiveConversationMeta()

        guard let driver = activeDriver else { return }
        Task {
            let liveUpdated = await driver.retune(model: model, effort: resolvedEffort)
            if liveUpdated {
                return
            }
            if isBusy {
                pendingRetuneAfterTurn = true
                setPendingSwitchBanner(Strings.AgentChat.pendingRetuneNote)
            } else {
                await teardownDriver()
                if hasConversationTurns {
                    let display = modelOption?.name ?? (model.isEmpty ? Strings.AgentChat.modelDefault : model)
                    appendNote(Strings.AgentChat.switchedModelNote(display))
                }
            }
        }
    }

    func switchToRateLimitFallbackAndContinue() {
        guard let fallback = rateLimitFallbackProvider else { return }
        setRateLimitFallbackProvider(nil)
        selectProvider(fallback, autoContinue: true)
    }

    // MARK: - Driver Lifecycle

    private func performProviderSwitch(
        to target: AgentProviderKind,
        model: String,
        effort: String,
        autoContinue: Bool
    ) {
        let previous = selectedProvider
        turnGeneration += 1
        cancelPendingBoot()
        cancelPendingRateLimit()
        pendingSwitchAfterTurn = nil
        setPendingSwitchBanner(nil)
        setRateLimitFallbackProvider(nil)
        lastRateLimitReset = nil
        setAuthRequiredProvider(nil)

        let hadTurns = hasConversationTurns
        let handoff: String
        if hadTurns && previous != target {
            let sourceItems: [ChatMessageItem]
            if hasOlderMessages {
                store.flush()
                let fullItems = store.loadItems(conversationID: activeConversationID)
                sourceItems = fullItems.isEmpty ? items : fullItems
            } else {
                sourceItems = items
            }
            handoff = store.buildHandoffLead(
                conversationID: activeConversationID,
                items: sourceItems,
                from: previous,
                to: target
            )
        } else {
            handoff = ""
        }

        // Detach any existing CLI process immediately so switching providers
        // updates UI state and preferences synchronously without waiting on subprocess teardown.
        detachAndCloseDriverInBackground()

        selectedProvider = target
        selectedModel = model
        selectedEffort = effort
        normalizeSelectionForCurrentModels()
        if previous != target {
            activeNativeSessionID = nil
            pendingLead = handoff
        }
        persistSelectedPreferences()
        updateActiveConversationMeta()

        if hadTurns && previous != target {
            appendNote(Strings.AgentChat.switchedProviderNote(target.displayName))
        }

        if autoContinue {
            sendMessage(Strings.AgentChat.continueAfterSwitchPrompt(target.displayName))
        }
    }

    private func detachAndCloseDriverInBackground() {
        flushBufferedDelta()
        cleanupBox.clearTask(.idleDriver, cancel: true)
        driverIdleSince = nil
        driverGeneration += 1
        cleanupBox.clearTask(.driverEvent, cancel: true)
        if let driver = activeDriver {
            activeDriver = nil
            Task { [weak self] in
                await driver.close()
                await MainActor.run {
                    guard let self, self.activeDriver == nil else { return }
                    self.toolBridge.stop()
                }
            }
        } else {
            toolBridge.stop()
        }
    }

    private func drainQueuedMessagesIfReady() async {
        guard !queuedMessages.isEmpty,
              !isBusy,
              !isBootingDriver,
              !isHandlingRateLimit,
              activeLimitWaitDueAt == nil else {
            return
        }
        let combined = queuedMessages.joined(separator: "\n\n")
        clearQueuedMessages()
        await dispatchToDriver(combined)
    }

    private func dispatchToDriver(_ text: String) async {
        let expectedConvID = activeConversationID
        let expectedTransition = conversationTransitionGeneration
        let expectedTurnGen = turnGeneration
        isDispatchingToDriver = true
        syncIdleDriverTimer()
        defer {
            isDispatchingToDriver = false
            syncIdleDriverTimer()
        }

        if activeDriver == nil {
            let started = await bootDriver()
            guard started else { return }
        }
        guard activeConversationID == expectedConvID,
              conversationTransitionGeneration == expectedTransition,
              turnGeneration == expectedTurnGen,
              let driver = activeDriver else { return }

        inFlightMessage = text
        var segments: [String] = []
        let now = Date()
        let needsTimeAnchor: Bool = {
            guard let last = lastTimeAnchorSentAt else { return true }
            if !Calendar.current.isDate(last, inSameDayAs: now) { return true }
            return now.timeIntervalSince(last) >= 900
        }()
        if needsTimeAnchor {
            segments.append(MarginToolBridge.dynamicTimeAnchor(now: now))
            lastTimeAnchorSentAt = now
        }
        if !pendingLead.isEmpty {
            segments.append(pendingLead)
            pendingLead = ""
            segments.append("[User message]\n\(text)")
        } else {
            segments.append(text)
        }
        let payload = segments.joined(separator: "\n\n")

        do {
            try await driver.send(payload)
        } catch {
            finalizeRunningToolSteps(as: .failed)
            setPhase(.error)
            appendNote(AgentErrorTranslator.friendlyMessage(raw: error.localizedDescription, agentName: selectedProvider.displayName))
        }
    }

    private func bootDriver() async -> Bool {
        guard !isBootingDriver else { return false }
        isBootingDriver = true
        bootGeneration += 1
        let myBootGen = bootGeneration

        let expectedConvID = activeConversationID
        let expectedTransition = conversationTransitionGeneration
        let expectedProvider = selectedProvider

        // Mark warming synchronously before any `await` so concurrent sends queue instead of double-booting.
        setPhase(.warming)
        if turnStartedAt == nil { setTurnStartedAt(Date()) }
        let startingMsg = Strings.AgentChat.startingAgent(expectedProvider.displayName)
        setStatusBanner(startingMsg)
        setActiveStepSummary(startingMsg)
        quietSeconds = 0
        holdUntil = Date.distantPast

        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            var booted = false
            defer {
                if self.bootGeneration == myBootGen {
                    self.isBootingDriver = false
                    self.cleanupBox.clearBootTask(cancel: false)
                }
                // If this boot was superseded while another conversation already queued messages,
                // ensure those queued messages are not left stranded.
                if !booted,
                   !self.queuedMessages.isEmpty,
                   self.activeDriver == nil,
                   !self.isBootingDriver,
                   !self.isBusy,
                   !self.isHandlingRateLimit,
                   self.activeLimitWaitDueAt == nil {
                    Task { @MainActor [weak self] in
                        await self?.drainQueuedMessagesIfReady()
                    }
                }
            }

            @MainActor func isStillCurrent() -> Bool {
                !Task.isCancelled
                    && self.bootGeneration == myBootGen
                    && self.activeConversationID == expectedConvID
                    && self.conversationTransitionGeneration == expectedTransition
                    && self.selectedProvider == expectedProvider
            }

            let resolvedPATH = await ShellPathResolver.shared.resolvedPATH()
            guard isStillCurrent() else { return false }

            let executablePath: String
            if let cli = self.discoveredCLIs.first(where: { $0.kind == expectedProvider }) {
                executablePath = cli.executablePath
            } else if let direct = AgentEnvironmentBuilder.findExecutable(
                for: expectedProvider,
                in: resolvedPATH
            ) {
                executablePath = direct
                self.refreshInstalledCLIs()
            } else if self.driverFactory != nil {
                executablePath = ""
            } else {
                self.setStatusBanner(nil)
                self.setActiveStepSummary(nil)
                self.setTurnStartedAt(nil)
                self.appendNote(Strings.AgentChat.cliNotInstalled(expectedProvider.displayName))
                self.setPhase(.error)
                return false
            }

            let bridgeContext = await self.toolBridge.prepareContext()
            guard isStillCurrent() else { return false }

            let env = AgentEnvironmentBuilder.build(
                resolvedPATH: resolvedPATH,
                extra: bridgeContext.environmentExtras
            )

            var effectiveModel = self.selectedModel
            var effectiveEffort = self.selectedEffort
            if expectedProvider == .antigravity {
                if effectiveModel.isEmpty,
                   let fallback = Self.resolveAntigravityFallbackModel(from: self.availableModels) {
                    effectiveModel = fallback.model
                    if effectiveEffort.isEmpty {
                        effectiveEffort = fallback.effort
                    }
                }
                if !effectiveModel.isEmpty {
                    let supported = self.availableModels.first(where: { $0.id == effectiveModel })?.efforts ?? []
                    if !supported.isEmpty && effectiveEffort.isEmpty {
                        effectiveEffort = supported.contains("high") ? "high" : (supported.first ?? "")
                    }
                }
            }

            let config = AgentDriverConfig(
                kind: expectedProvider,
                executablePath: executablePath,
                workingDirectory: bridgeContext.workingDirectory,
                environment: env,
                resumeSessionID: self.activeNativeSessionID,
                model: effectiveModel.isEmpty ? nil : effectiveModel,
                effort: effectiveEffort.isEmpty ? nil : effectiveEffort,
                askBeforeAct: self.askBeforeAct,
                systemNotes: bridgeContext.systemNotes
            )

            let driver: any AgentDriver
            if let driverFactory = self.driverFactory {
                driver = driverFactory(config)
            } else {
                switch expectedProvider {
                case .claude:
                    driver = ClaudeDriver(config: config)
                case .codex:
                    driver = CodexDriver(config: config)
                case .antigravity:
                    driver = AcpDriver(config: config, tuneMode: .levelSuffix)
                case .codebuddy:
                    var args = [
                        "--acp",
                        "--permission-mode", config.askBeforeAct ? "default" : "bypassPermissions"
                    ]
                    if let model = config.model, !model.isEmpty {
                        args += ["--model", model]
                    }
                    if let effort = config.effort, !effort.isEmpty {
                        args += ["--effort", effort]
                    }
                    driver = AcpDriver(config: config, extraArguments: args, tuneMode: .configOption)
                }
            }

            self.driverGeneration += 1
            let generation = self.driverGeneration
            self.activeDriver = driver

            let eventTask = Task { [weak self] in
                for await event in driver.events {
                    guard !Task.isCancelled else { break }
                    await self?.handleDriverEvent(event, generation: generation)
                }
            }
            self.cleanupBox.setTask(.driverEvent, eventTask)

            do {
                try await withTaskCancellationHandler {
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            try await driver.start()
                        }
                        group.addTask {
                            try await Task.sleep(nanoseconds: 45_000_000_000)
                            await driver.close()
                            throw PosixProcessError.spawnFailed(config.kind.executableName, ETIMEDOUT)
                        }
                        try await group.next()
                        group.cancelAll()
                    }
                } onCancel: {
                    Task { await driver.close() }
                }
                guard generation == self.driverGeneration, isStillCurrent() else {
                    await driver.close()
                    return false
                }
                self.setStatusBanner(nil)
                if self.phase == .warming {
                    self.setPhase(.idle)
                }
                self.syncIdleDriverTimer()
                booted = true
                return true
            } catch {
                // If conversation, stop, or generation changed while booting, discard silently.
                guard generation == self.driverGeneration, isStillCurrent() else {
                    await driver.close()
                    return false
                }

                // If resuming an expired session failed at boot, retry once cleanly with a fresh session + recap.
                if self.activeNativeSessionID != nil,
                   AgentErrorTranslator.isSessionLost(error.localizedDescription) {
                    self.activeNativeSessionID = nil
                    self.updateActiveConversationMeta()
                    self.pendingLead = AgentTranscriptStore.buildRecoveryRecap(items: self.items)
                    await self.teardownDriver()
                    if self.bootGeneration == myBootGen {
                        self.isBootingDriver = false
                        self.cleanupBox.clearBootTask(cancel: false)
                    }
                    let retried = await self.bootDriver()
                    booted = retried
                    return retried
                }

                await self.teardownDriver()
                self.setStatusBanner(nil)
                self.setActiveStepSummary(nil)
                self.setTurnStartedAt(nil)
                self.setPhase(.error)
                let kind = AgentErrorTranslator.classify(error.localizedDescription)
                if kind == .authRequired {
                    self.setAuthRequiredProvider(expectedProvider)
                }
                self.appendNote(AgentErrorTranslator.friendlyMessage(raw: error.localizedDescription, kind: kind, agentName: expectedProvider.displayName))
                return false
            }
        }
        cleanupBox.setBootTask(task)
        return await task.value
    }

    private func teardownDriver() async {
        cancelPendingBoot()
        flushAndPersistStreamedItem()
        finalizeRunningToolSteps(as: isBusy ? .failed : .completed)
        cleanupBox.clearTask(.idleDriver, cancel: true)
        driverIdleSince = nil
        driverGeneration += 1
        cleanupBox.clearTask(.driverEvent, cancel: true)
        if let driver = activeDriver {
            activeDriver = nil
            await driver.close()
        }
        if activeDriver == nil {
            toolBridge.stop()
        }
    }

    private static func redactSecrets(in line: String) -> String {
        line
            .replacingOccurrences(of: #"Bearer\s+[A-Za-z0-9._-]+"#, with: "Bearer [REDACTED]", options: .regularExpression)
            .replacingOccurrences(of: #"MARGIN_AGENT_TOKEN=[^\s"']+"#, with: "MARGIN_AGENT_TOKEN=[REDACTED]", options: .regularExpression)
    }

    // MARK: - Event Processing

    private func handleDriverEvent(_ event: AgentEvent, generation: Int) async {
        guard generation == driverGeneration else { return }

        quietSeconds = 0
        setIsStuck(false)

        switch event {
        case .nativeSessionID(let sid):
            if activeNativeSessionID != sid {
                activeNativeSessionID = sid
                updateActiveConversationMeta(bumpUpdatedAt: false, immediateSave: false)
            }

        case .alive:
            break

        case .log(let line):
            NSLog("[Margin AgentChat %@] %@", selectedProvider.rawValue, Self.redactSecrets(in: line))

        case .waitHint(let ms):
            let extended = Date().addingTimeInterval(TimeInterval(ms) / 1000.0 + 60.0)
            if extended > holdUntil { holdUntil = extended }

        case .rateLimitReset(let resetDate):
            lastRateLimitReset = resetDate

        case .retrying:
            setStatusBanner(Strings.AgentChat.retryingNote)

        case .freshFallback:
            activeNativeSessionID = nil
            updateActiveConversationMeta(bumpUpdatedAt: false, immediateSave: false)
            if pendingLead.isEmpty {
                pendingLead = AgentTranscriptStore.buildRecoveryRecap(items: items)
            }

        case .aiText(let text, let append, let key):
            inFlightMessage = ""
            recoveryAttemptedThisTurn = false
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            finalizeActiveThinkingDuration()
            if append {
                bufferDelta(text, key: key, provider: selectedProvider, isThinking: false)
            } else {
                flushAndPersistStreamedItem()
                let item = ChatMessageItem.assistant(text, key: key, provider: selectedProvider)
                items.append(item)
                persistItem(item)
            }

        case .thinking(let text, let append, let key):
            inFlightMessage = ""
            recoveryAttemptedThisTurn = false
            if thinkingStartedAt == nil {
                thinkingStartedAt = Date()
            }
            setActiveStepSummary(Strings.AgentChat.thinking)
            if append {
                bufferDelta(text, key: key, provider: selectedProvider, isThinking: true)
            } else {
                flushAndPersistStreamedItem()
                let item = ChatMessageItem.thinking(text, key: key, provider: selectedProvider)
                items.append(item)
                persistItem(item)
            }

        case .planUpdate(let steps):
            setActivePlanSteps(steps)

        case .toolUse(let label):
            let update = ToolStepUpdate(id: UUID().uuidString, title: label, status: .completed)
            applyToolStep(update)

        case .toolStep(let update):
            applyToolStep(update)

        case .ask(let card):
            flushAndPersistStreamedItem()
            var item = ChatMessageItem.ask(card, provider: selectedProvider)
            if items.contains(where: { $0.id == item.id }) {
                item = ChatMessageItem(
                    id: "\(item.id)-\(UUID().uuidString.prefix(8).lowercased())",
                    kind: .ask,
                    text: item.text,
                    askCard: card,
                    timestamp: item.timestamp,
                    provider: selectedProvider
                )
            }
            items.append(item)
            if turnStartedAt == nil { setTurnStartedAt(Date()) }
            setPhase(.asking)
            persistItem(item)

        case .askResolved(let id):
            markAskResolved(id: id)
            if phase == .asking, !hasPendingAsks {
                setPhase(.running)
            }

        case .turnPhase(let nextPhase, let errorText, let knownKind):
            flushAndPersistStreamedItem()

            // Mid-turn session expiration self-healing (e.g. ACP session/load succeeded optimistically).
            if nextPhase == .error,
               let errorText,
               AgentErrorTranslator.isSessionLost(errorText),
               !recoveryAttemptedThisTurn {
                recoveryAttemptedThisTurn = true
                let retryText = inFlightMessage
                inFlightMessage = ""
                activeNativeSessionID = nil
                updateActiveConversationMeta()
                pendingLead = AgentTranscriptStore.buildRecoveryRecap(items: items)
                appendNote(Strings.AgentChat.sessionRecoveredNote)
                await teardownDriver()
                if !retryText.isEmpty {
                    await dispatchToDriver(retryText)
                }
                return
            }

            if nextPhase == .running || nextPhase == .asking {
                if turnStartedAt == nil { setTurnStartedAt(Date()) }
            } else {
                setStatusBanner(nil)
                setActiveStepSummary(nil)
                finalizeActiveThinkingDuration()
                finalizeRunningToolSteps(as: (nextPhase == .error || nextPhase == .gone) ? .failed : .completed)
                holdUntil = Date.distantPast
                resolveAllOpenAsks()
                if nextPhase == .done {
                    inFlightMessage = ""
                    recoveryAttemptedThisTurn = false
                    setActivePlanSteps([])
                    lastRateLimitReset = nil
                    limitOrchestrator.recordTurnSuccess(for: activeConversationID)
                }
            }

            let resolvedPhase: AgentTurnPhase = (hasPendingAsks && nextPhase != .gone) ? .asking : nextPhase
            if resolvedPhase == .idle || resolvedPhase == .done || resolvedPhase == .error || resolvedPhase == .gone {
                setTurnStartedAt(nil)
            } else if turnStartedAt == nil {
                setTurnStartedAt(Date())
            }

            var resolvedErrorKind: AgentErrorKind?
            if nextPhase == .error, let errorText {
                let kind = knownKind ?? AgentErrorTranslator.classify(errorText)
                resolvedErrorKind = kind
                if kind == .authRequired {
                    setAuthRequiredProvider(selectedProvider)
                }
                let capturedReset = lastRateLimitReset
                lastRateLimitReset = nil
                if kind == .rateLimit {
                    setRateLimitFallbackProvider(discoveredCLIs.first(where: { $0.kind != selectedProvider })?.kind)
                    let convID = activeConversationID
                    let capturedConvGen = conversationTransitionGeneration
                    let capturedTurnGen = turnGeneration
                    let curProvider = selectedProvider
                    let curModel = selectedModel
                    let mode = limitMode
                    let fallbacks = limitFallbacks
                    let clis = discoveredCLIs
                    let qService = quotaService
                    isHandlingRateLimit = true
                    let task = Task { [weak self] in
                        guard let self else { return }
                        let decision = await self.limitOrchestrator.handleRateLimit(
                            conversationID: convID,
                            currentProvider: curProvider,
                            currentModel: curModel,
                            resetAt: capturedReset,
                            mode: mode,
                            fallbacks: fallbacks,
                            discoveredCLIs: clis,
                            quotaService: qService,
                            rawError: errorText
                        )
                        guard !Task.isCancelled,
                              convID == self.activeConversationID,
                              capturedConvGen == self.conversationTransitionGeneration,
                              capturedTurnGen == self.turnGeneration else { return }
                        self.isHandlingRateLimit = false
                        self.cleanupBox.clearTask(.rateLimit, cancel: false)
                        switch decision {
                        case .stopped:
                            self.setActiveLimitWaitDueAt(nil)
                        case .waitingUntil(let dueAt):
                            self.setActiveLimitWaitDueAt(dueAt)
                        case .switchTo(let spec):
                            self.setActiveLimitWaitDueAt(nil)
                            let targetLabel = spec.model.isEmpty ? spec.provider.displayName : "\(spec.provider.displayName) · \(spec.model)"
                            self.appendNote(Strings.AgentChat.limitAutoSwitched(targetLabel))
                            self.selectProvider(spec.provider, model: spec.model, effort: spec.effort, autoContinue: true)
                        }
                    }
                    cleanupBox.setTask(.rateLimit, task)
                }
                let friendly = AgentErrorTranslator.friendlyMessage(
                    raw: errorText,
                    kind: kind,
                    agentName: selectedProvider.displayName,
                    resetAt: capturedReset
                )
                appendNote(friendly)
            }

            setPhase(resolvedPhase)
            persistDirtyStreamedItem()
            updateActiveConversationMeta(bumpUpdatedAt: true, immediateSave: nextPhase == .done || nextPhase == .error)

            if nextPhase == .done || nextPhase == .error || nextPhase == .idle {
                if let pendingSwitch = pendingSwitchAfterTurn {
                    performProviderSwitch(
                        to: pendingSwitch.provider,
                        model: pendingSwitch.model,
                        effort: pendingSwitch.effort,
                        autoContinue: pendingSwitch.autoContinue
                    )
                    return
                }
                if pendingRetuneAfterTurn {
                    pendingRetuneAfterTurn = false
                    setPendingSwitchBanner(nil)
                    await teardownDriver()
                }
                if !queuedMessages.isEmpty,
                   !isHandlingRateLimit,
                   activeLimitWaitDueAt == nil,
                   resolvedErrorKind != .rateLimit {
                    let combined = queuedMessages.joined(separator: "\n\n")
                    clearQueuedMessages()
                    await dispatchToDriver(combined)
                }
            }

        case .exited(let errorText):
            flushAndPersistStreamedItem()
            finalizeActiveThinkingDuration()
            finalizeRunningToolSteps(as: (errorText?.isEmpty == false) ? .failed : .completed)
            cleanupBox.clearTask(.idleDriver, cancel: true)
            driverIdleSince = nil
            activeDriver = nil
            toolBridge.stop()
            setStatusBanner(nil)
            setActiveStepSummary(nil)
            setTurnStartedAt(nil)
            resolveAllOpenAsks()
            if let errorText, !errorText.isEmpty {
                let kind = AgentErrorTranslator.classify(errorText)
                if kind == .authRequired {
                    setAuthRequiredProvider(selectedProvider)
                }
                appendNote(AgentErrorTranslator.friendlyMessage(raw: errorText, kind: kind, agentName: selectedProvider.displayName))
            }
            setPhase(.idle)
            persistDirtyStreamedItem()
            updateActiveConversationMeta(bumpUpdatedAt: false, immediateSave: true)
        }
    }

    // MARK: - Streaming Batching (40ms)

    private func finalizeActiveThinkingDuration() {
        guard let started = thinkingStartedAt else { return }
        thinkingStartedAt = nil
        let elapsed = max(0, Date().timeIntervalSince(started))
        if let idx = items.lastIndex(where: { $0.kind == .thinking && $0.thinkingDurationSeconds == nil }) {
            items[idx].thinkingDurationSeconds = elapsed
            persistItem(items[idx], bumpMeta: false)
        }
    }

    private func finalizeRunningToolSteps(as terminalStatus: ToolStepStatus) {
        let now = Date()
        for idx in items.indices where items[idx].kind == .tools {
            guard items[idx].toolSteps.contains(where: { $0.status == .running }) else { continue }
            var updated = items[idx]
            for stepIdx in updated.toolSteps.indices where updated.toolSteps[stepIdx].status == .running {
                updated.toolSteps[stepIdx].status = terminalStatus
                if updated.toolSteps[stepIdx].finishedAt == nil {
                    updated.toolSteps[stepIdx].finishedAt = now
                }
            }
            items[idx] = updated
            if dirtyToolItemID == updated.id {
                dirtyToolItemID = nil
            }
            if !activeConversationID.isEmpty {
                store.appendItem(updated, conversationID: activeConversationID)
            }
        }
    }

    private func applyToolStep(_ update: ToolStepUpdate) {
        flushAndPersistStreamedItem()
        finalizeActiveThinkingDuration()
        inFlightMessage = ""
        recoveryAttemptedThisTurn = false
        if update.status == .running {
            setActiveStepSummary(Strings.AgentChat.runningStepPrefix(update.title))
        } else {
            setActiveStepSummary(nil)
        }
        let now = Date()
        var shouldPersistImmediately = true
        if var last = items.last, last.kind == .tools {
            if let existingIdx = last.toolSteps.firstIndex(where: { $0.id == update.id }) {
                let existing = last.toolSteps[existingIdx]
                let nextDetail = (update.detail?.isEmpty == false) ? update.detail : existing.detail
                let nextSummary = (update.outputSummary?.isEmpty == false) ? update.outputSummary : existing.outputSummary
                let statusChanged = existing.status != update.status
                if existing.title == update.title,
                   existing.detail == nextDetail,
                   !statusChanged,
                   existing.outputSummary == nextSummary {
                    return
                }
                last.toolSteps[existingIdx].title = update.title
                last.toolSteps[existingIdx].detail = nextDetail
                last.toolSteps[existingIdx].status = update.status
                last.toolSteps[existingIdx].outputSummary = nextSummary
                if update.status != .running, last.toolSteps[existingIdx].finishedAt == nil {
                    last.toolSteps[existingIdx].finishedAt = now
                }
                if existingIdx < last.toolLabels.count {
                    last.toolLabels[existingIdx] = update.title
                }
                // Coalesce repeated `.running` progress deltas on the same step instead of
                // rewriting conversations.json and appending duplicate JSONL rows on every chunk.
                shouldPersistImmediately = statusChanged || update.status != .running
            } else {
                let step = ChatToolStep(
                    id: update.id,
                    title: update.title,
                    detail: update.detail,
                    status: update.status,
                    outputSummary: update.outputSummary,
                    startedAt: now,
                    finishedAt: update.status == .running ? nil : now
                )
                last.toolSteps = Array((last.toolSteps + [step]).suffix(40))
                last.toolLabels = Array((last.toolLabels + [update.title]).suffix(40))
                last.toolCount += 1
            }
            items[items.count - 1] = last
        } else {
            let step = ChatToolStep(
                id: update.id,
                title: update.title,
                detail: update.detail,
                status: update.status,
                outputSummary: update.outputSummary,
                startedAt: now,
                finishedAt: update.status == .running ? nil : now
            )
            items.append(.tools(firstStep: step, provider: selectedProvider, at: now))
        }
        if let updated = items.last {
            if shouldPersistImmediately {
                if dirtyToolItemID == updated.id { dirtyToolItemID = nil }
                persistItem(updated, bumpMeta: false)
            } else {
                dirtyToolItemID = updated.id
            }
        }
    }

    private func bufferDelta(_ text: String, key: Int, provider: AgentProviderKind, isThinking: Bool) {
        if bufferedDeltaKey != nil && (bufferedDeltaKey != key || bufferedDeltaIsThinking != isThinking) {
            flushAndPersistStreamedItem()
        }
        bufferedDeltaKey = key
        bufferedDeltaProvider = provider
        bufferedDeltaIsThinking = isThinking
        bufferedDeltaText += text

        guard !cleanupBox.hasTask(.deltaFlush) else { return }
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            self?.flushBufferedDelta()
        }
        cleanupBox.setTask(.deltaFlush, task)
    }

    private func flushBufferedDelta() {
        cleanupBox.clearTask(.deltaFlush, cancel: true)
        guard !bufferedDeltaText.isEmpty,
              let key = bufferedDeltaKey,
              let provider = bufferedDeltaProvider else { return }
        let chunk = bufferedDeltaText
        let targetKind: ChatItemKind = bufferedDeltaIsThinking ? .thinking : .assistant
        bufferedDeltaText = ""

        if var last = items.last, last.kind == targetKind, last.messageKey == key {
            last.text += chunk
            items[items.count - 1] = last
            dirtyStreamedItemID = last.id
        } else {
            persistDirtyStreamedItem()
            let created: ChatMessageItem = targetKind == .thinking
                ? .thinking(chunk, key: key, provider: provider)
                : .assistant(chunk, key: key, provider: provider)
            items.append(created)
            dirtyStreamedItemID = created.id
        }
    }

    private func persistDirtyStreamedItem() {
        if let dirtyID = dirtyStreamedItemID {
            dirtyStreamedItemID = nil
            if let item = items.last(where: { $0.id == dirtyID }) {
                persistItem(item, bumpMeta: true)
            }
        }
        if let dirtyToolID = dirtyToolItemID {
            dirtyToolItemID = nil
            if let item = items.last(where: { $0.id == dirtyToolID }) {
                persistItem(item, bumpMeta: false)
            }
        }
    }

    private func flushAndPersistStreamedItem() {
        flushBufferedDelta()
        persistDirtyStreamedItem()
    }

    // MARK: - Helpers

    private var hasPendingAsks: Bool {
        items.contains { $0.kind == .ask && $0.askCard?.isResolved == false }
    }

    private var hasConversationTurns: Bool {
        items.contains { $0.kind == .user || $0.kind == .assistant }
    }

    private func markAskResolved(id: String) {
        guard let idx = items.lastIndex(where: { $0.kind == .ask && $0.askCard?.id == id }) else { return }
        items[idx].askCard?.isResolved = true
        persistItem(items[idx])
    }

    private func resolveAllOpenAsks() {
        for idx in items.indices where items[idx].kind == .ask && items[idx].askCard?.isResolved == false {
            items[idx].askCard?.isResolved = true
            persistItem(items[idx])
        }
    }

    private func appendNote(_ text: String) {
        flushAndPersistStreamedItem()
        if items.last?.kind == .note, items.last?.text == text { return }
        let item = ChatMessageItem.note(text)
        items.append(item)
        persistItem(item)
    }

    private func recordSentInput(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        inputHistory.removeAll { $0 == trimmed }
        inputHistory.append(trimmed)
        if inputHistory.count > 80 {
            inputHistory = Array(inputHistory.suffix(80))
        }
        store.recordInputHistory(trimmed)
    }

    private func loadInitialState() {
        conversations = store.loadConversations()
        if let first = conversations.first {
            activeConversationID = first.id
            selectedProvider = first.provider
            selectedModel = first.model
            selectedEffort = first.effort
            activeNativeSessionID = first.nativeSessionID
            let page = store.loadRecentItems(conversationID: first.id, limit: 80)
            items = page.items
            hasOlderMessages = page.hasMoreOlder
        } else {
            let defaultProvider = preferences.defaultProvider ?? discoveredCLIs.first?.kind ?? .claude
            let saved = preferences.savedTune(for: defaultProvider)
            let initial = AgentConversationMeta(
                id: UUID().uuidString,
                title: Strings.AgentChat.newConversation,
                provider: defaultProvider,
                model: saved.model,
                effort: saved.effort,
                nativeSessionID: nil,
                updatedAt: Date()
            )
            conversations = [initial]
            activeConversationID = initial.id
            selectedProvider = initial.provider
            selectedModel = initial.model
            selectedEffort = initial.effort
            store.saveConversations(conversations)
        }
    }

    private func persistSelectedPreferences() {
        preferences.defaultProvider = selectedProvider
        preferences.lastTuneByProvider[selectedProvider.rawValue] = AgentSavedTune(
            model: selectedModel,
            effort: selectedEffort
        )
        preferencesStore.save(preferences)
    }

    private func normalizeSelectionForCurrentModels() {
        let models = availableModels
        if !selectedModel.isEmpty, !models.contains(where: { $0.id == selectedModel }) {
            // Keep saved model only if the catalog is still empty/default-only (still discovering).
            if models.count > 1 {
                selectedModel = ""
            }
        }
        let supported = models.first(where: { $0.id == selectedModel })?.efforts ?? []
        if !selectedEffort.isEmpty, !supported.contains(selectedEffort) {
            selectedEffort = ""
        }
        if selectedProvider == .antigravity, !selectedModel.isEmpty, !supported.isEmpty, selectedEffort.isEmpty {
            let nextEffort = supported.contains("high") ? "high" : (supported.first ?? "")
            if selectedEffort != nextEffort {
                selectedEffort = nextEffort
            }
        }
    }

    private func updateConversationTitle(from text: String) {
        let cleaned = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let title = cleaned.count > 26 ? String(cleaned.prefix(25)) + "…" : cleaned
        if let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) {
            conversations[idx].title = title
            conversations[idx].updatedAt = Date()
            lastMetaUpdatedAtBump = conversations[idx].updatedAt
            scheduleSaveConversations(immediate: true)
        }
    }

    private func updateActiveConversationMeta(bumpUpdatedAt: Bool = true, immediateSave: Bool = false) {
        guard let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) else { return }
        var meta = conversations[idx]
        var changed = false
        if meta.provider != selectedProvider { meta.provider = selectedProvider; changed = true }
        if meta.model != selectedModel { meta.model = selectedModel; changed = true }
        if meta.effort != selectedEffort { meta.effort = selectedEffort; changed = true }
        if meta.nativeSessionID != activeNativeSessionID { meta.nativeSessionID = activeNativeSessionID; changed = true }

        let now = Date()
        if bumpUpdatedAt && (changed || immediateSave || now.timeIntervalSince(lastMetaUpdatedAtBump) >= 2.0) {
            meta.updatedAt = now
            lastMetaUpdatedAtBump = now
            changed = true
        }
        guard changed else { return }
        conversations[idx] = meta
        scheduleSaveConversations(immediate: immediateSave)
    }

    private func scheduleSaveConversations(immediate: Bool) {
        if immediate {
            cleanupBox.clearTask(.conversationsSave, cancel: true)
            store.saveConversations(conversations)
            return
        }
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            self.cleanupBox.clearTask(.conversationsSave, cancel: false)
            self.store.saveConversations(self.conversations)
        }
        cleanupBox.setTask(.conversationsSave, task)
    }

    /// `agy acp` requires an explicit model ID on every session; when the user keeps "Default",
    /// pick a reliable concrete model and matching effort so the first prompt never fails.
    nonisolated static func resolveAntigravityFallbackModel(
        from models: [AgentModelOption]
    ) -> (model: String, effort: String)? {
        let concrete = models.filter { !$0.id.isEmpty }
        guard !concrete.isEmpty else { return nil }
        let preferredIDs = ["gemini-4-neon", "gemini-4-carbon", "gemini-4-hydrogen", "gemini-helium"]
        let chosen = preferredIDs.compactMap { id in concrete.first(where: { $0.id == id }) }.first
            ?? concrete.first!
        let effort = chosen.efforts.isEmpty
            ? ""
            : (chosen.efforts.contains("high") ? "high" : (chosen.efforts.first ?? ""))
        return (chosen.id, effort)
    }

    nonisolated static func plainPreview(from raw: String, maxLength: Int = 80) -> String {
        let strippedLines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { rawLine -> String? in
                var line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) { return nil }
                if line.hasPrefix("#") {
                    line = line.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                } else {
                    line = line.replacingOccurrences(of: #"^>\s*"#, with: "", options: .regularExpression)
                    line = line.replacingOccurrences(of: #"^(?:[-*+]\s+(?:\[[ xX]\]\s+)?|\d+[.)]\s+)"#, with: "", options: .regularExpression)
                }
                let plain = AgentInlineMarkdown.plainText(line)
                    .replacingOccurrences(of: "\u{2009}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return plain.isEmpty ? nil : plain
            }
        let joined = strippedLines.joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard joined.count > maxLength else { return joined }
        return String(joined.prefix(max(1, maxLength - 1))) + "…"
    }

    private func persistItem(_ item: ChatMessageItem, bumpMeta: Bool = true) {
        guard !activeConversationID.isEmpty else { return }
        store.appendItem(item, conversationID: activeConversationID)
        var previewChanged = false
        if item.kind == .user || item.kind == .assistant {
            let preview = Self.plainPreview(from: item.text)
            if !preview.isEmpty,
               let idx = conversations.firstIndex(where: { $0.id == activeConversationID }),
               conversations[idx].lastPreview != preview {
                conversations[idx].lastPreview = preview
                previewChanged = true
            }
        }
        if bumpMeta || previewChanged {
            updateActiveConversationMeta(bumpUpdatedAt: bumpMeta, immediateSave: false)
        }
    }

    private func persistCurrentItems() {
        guard !activeConversationID.isEmpty else { return }
        store.saveItems(items, conversationID: activeConversationID)
        updateActiveConversationMeta(bumpUpdatedAt: true, immediateSave: true)
    }

    // MARK: - Sleep-Aware Watchdog

    private func installWakeObserver() {
        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.lastTickAt = Date()
                self?.syncIdleDriverTimer()
                self?.limitOrchestrator.reconcileAfterWake()
            }
        }
        cleanupBox.setWakeObserver(observer)
    }

    private var isDriverEligibleForIdleTeardown: Bool {
        activeDriver != nil
            && !isBusy
            && !isDispatchingToDriver
            && queuedMessages.isEmpty
            && activeLimitWaitDueAt == nil
            && pendingSwitchAfterTurn == nil
            && !pendingRetuneAfterTurn
    }

    private func syncIdleDriverTimer() {
        guard isDriverEligibleForIdleTeardown else {
            cleanupBox.clearTask(.idleDriver, cancel: true)
            driverIdleSince = nil
            return
        }

        let timeout = isPanelVisible ? idleDriverTimeoutWhileOpen : idleDriverTimeoutWhileCollapsed
        guard timeout > 0 else {
            cleanupBox.clearTask(.idleDriver, cancel: true)
            return
        }

        let now = Date()
        let idleStart = driverIdleSince ?? now
        driverIdleSince = idleStart
        let remaining = max(0, timeout - now.timeIntervalSince(idleStart))
        let generation = driverGeneration

        let task = Task { [weak self] in
            if remaining > 0 {
                let nanos = UInt64(remaining * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
            guard !Task.isCancelled, let self else { return }
            guard generation == self.driverGeneration, self.isDriverEligibleForIdleTeardown else { return }
            await self.teardownDriver()
        }
        cleanupBox.setTask(.idleDriver, task)
    }

    private func syncWatchdogForPhase() {
        if phase == .running {
            guard !cleanupBox.hasTask(.watchdog) else { return }
            lastTickAt = Date()
            let task = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    guard !Task.isCancelled, let self else { break }
                    let now = Date()
                    let dt = now.timeIntervalSince(self.lastTickAt)
                    self.lastTickAt = now
                    // Skip large gaps caused by macOS sleep so waking never falsely triggers stuck.
                    guard self.phase == .running, !self.isStuck, dt < 45, now >= self.holdUntil else { continue }
                    self.quietSeconds += dt
                    if self.quietSeconds >= self.stuckThresholdSeconds {
                        self.setIsStuck(true)
                    }
                }
            }
            cleanupBox.setTask(.watchdog, task)
        } else {
            cleanupBox.clearTask(.watchdog, cancel: true)
        }
    }
}
