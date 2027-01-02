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
    /// When set (e.g. "Edit & Resend"), the composer adopts this draft text and clears the request.
    var composerDraftInjection: (id: UUID, text: String)?
    /// Preserved across sidebar collapse/unmount cycles so toggling the AI panel never loses active chips.
    var composerSelectedSlash: AgentComposerSlashSelection?
    var composerSelectedContexts: [AgentContextMentionKind] = []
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

    private let store: AgentTranscriptStore
    private let toolBridge: MarginToolBridge
    private let pidRegistry: AgentPidRegistry
    private let preferencesStore: AgentPreferencesStore
    private let modelCacheStore: AgentModelCacheStore
    private let quotaService: AgentQuotaService
    private let limitOrchestrator: AgentLimitOrchestrator
    private var preferences: AgentChatPreferences

    private var activeDriver: (any AgentDriver)?
    private var driverEventTask: Task<Void, Never>?
    private var driverGeneration = 0
    private var conversationTransitionGeneration = 0
    private var isBootingDriver = false
    private var activeNativeSessionID: String?
    private var dirtyStreamedItemID: String?
    private var turnGenUIItemID: String?
    private var turnPlanPreviewItemID: String?

    private var pendingLead: String = ""
    private(set) var queuedMessages: [String] = [] {
        didSet { syncIdleDriverTimer() }
    }
    private var queuedDisplayLabels: [String] = []
    private var inFlightMessage: String = ""
    private var lastTimeAnchorSentAt: Date?
    private var thinkingStartedAt: Date?
    private var recoveryAttemptedThisTurn = false
    private var lastRateLimitReset: Date?

    private var pendingRetuneAfterTurn = false
    private var pendingSwitchAfterTurn: (provider: AgentProviderKind, model: String, effort: String, autoContinue: Bool)?

    // Streaming delta batching (40ms window to keep 120Hz UI smooth).
    private var bufferedDeltaText = ""
    private var bufferedDeltaKey: Int?
    private var bufferedDeltaProvider: AgentProviderKind?
    private var bufferedDeltaIsThinking = false
    private var deltaFlushTask: Task<Void, Never>?
    private var draftSaveTask: Task<Void, Never>?
    private var pendingDrafts: [String: AgentDraftPayload?] = [:]
    private var quotaFetchTask: Task<Void, Never>?
    private var lastQuotaRefreshAt: Date = .distantPast

    // Sleep-aware stuck watchdog (active only while phase == .running for zero idle wakeups).
    private var watchdogTask: Task<Void, Never>?
    private var lastTickAt = Date()
    private var quietSeconds: TimeInterval = 0
    private var holdUntil = Date.distantPast
    private var wakeObserver: NSObjectProtocol?
    private let stuckThresholdSeconds: TimeInterval = 300
    private var hasBootstrapped = false

    // Automatic idle teardown for background CLI subprocesses (e.g. `agy acp`, `claude`, `codex`)
    // so unused sessions never keep 100+ MB resident for hours. Resumes transparently via `nativeSessionID`.
    private let idleDriverTimeoutWhileOpen: TimeInterval
    private let idleDriverTimeoutWhileCollapsed: TimeInterval
    private let driverFactory: ((AgentDriverConfig) -> any AgentDriver)?
    private var idleDriverTask: Task<Void, Never>?
    private var driverIdleSince: Date?
    private var isDispatchingToDriver = false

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

    // MARK: - Lifecycle

    func bootstrapIfNeeded() {
        if !hasBootstrapped {
            hasBootstrapped = true
            refreshSkillsInBackground()
            refreshInstalledCLIs(forceRefresh: false)
            return
        }
        if !isDiscovering && discoveredCLIs.isEmpty {
            refreshInstalledCLIs(forceRefresh: false)
        }
    }

    private func refreshSkillsInBackground() {
        Task.detached(priority: .utility) { [weak self] in
            let skills = AgentSkillDiscovery.discoverSkills()
            await MainActor.run { [weak self] in
                self?.discoveredSkills = skills
            }
        }
    }

    func refreshInstalledCLIs(forceRefresh: Bool = true) {
        if forceRefresh {
            refreshSkillsInBackground()
        }
        isDiscovering = true
        let cache = modelCacheStore
        Task { [weak self] in
            let found = await AgentCLIDiscovery.discoverInstalled(
                cacheStore: cache,
                forceRefresh: forceRefresh
            )
            await MainActor.run {
                guard let self else { return }
                self.discoveredCLIs = found
                self.isDiscovering = false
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
                self.updateActiveConversationMeta()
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
        limitOrchestrator.clearWait(for: activeConversationID)
        activeLimitWaitDueAt = nil
    }

    private func handleLimitResumeDue(conversationID: String) {
        guard conversationID == activeConversationID, !isBusy else { return }
        activeLimitWaitDueAt = nil
        rateLimitFallbackProvider = nil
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
        watchdogTask?.cancel()
        watchdogTask = nil
        idleDriverTask?.cancel()
        idleDriverTask = nil
        driverIdleSince = nil
        deltaFlushTask?.cancel()
        draftSaveTask?.cancel()
        draftSaveTask = nil
        for (convID, draft) in pendingDrafts {
            store.saveDraft(draft, conversationID: convID)
        }
        pendingDrafts.removeAll()
        driverEventTask?.cancel()
        quotaFetchTask?.cancel()
        limitOrchestrator.stopAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        flushAndPersistStreamedItem()
        if let last = items.last {
            store.appendItem(last, conversationID: activeConversationID)
        }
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
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            self.store.saveDraft(payload, conversationID: convID)
            self.pendingDrafts.removeValue(forKey: convID)
        }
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
        if wakeObserver == nil {
            installWakeObserver()
        }
        limitOrchestrator.restorePendingTimers()
        activeLimitWaitDueAt = limitOrchestrator.activeWait(for: activeConversationID)?.dueAt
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
            return try toolBridge.createInboxTask(title: title)
        } catch {
            appendNote(error.localizedDescription)
            return nil
        }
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
        let transitionToken = conversationTransitionGeneration
        Task {
            flushAndPersistStreamedItem()
            await teardownDriver()
            guard transitionToken == conversationTransitionGeneration else { return }
            pendingLead = ""
            clearQueuedMessages()
            inFlightMessage = ""
            authRequiredProvider = nil
            rateLimitFallbackProvider = nil
            lastRateLimitReset = nil
            activeLimitWaitDueAt = nil
            pendingSwitchBanner = nil
            statusBanner = nil
            activePlanSteps = []
            lastTimeAnchorSentAt = nil
            isStuck = false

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
            hasOlderMessages = false
            phase = .idle
            store.saveConversations(conversations)
        }
    }

    func selectConversation(id: String) {
        guard id != activeConversationID,
              let meta = conversations.first(where: { $0.id == id }) else { return }
        conversationTransitionGeneration += 1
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
            hasOlderMessages = page.hasMoreOlder
            pendingLead = ""
            clearQueuedMessages()
            inFlightMessage = ""
            authRequiredProvider = nil
            rateLimitFallbackProvider = nil
            lastRateLimitReset = nil
            activeLimitWaitDueAt = limitOrchestrator.activeWait(for: meta.id)?.dueAt
            pendingSwitchBanner = nil
            statusBanner = nil
            activePlanSteps = []
            lastTimeAnchorSentAt = nil
            isStuck = false
            phase = .idle
        }
    }

    func deleteConversation(id: String) {
        limitOrchestrator.clearWait(for: id)
        pendingDrafts.removeValue(forKey: id)
        if activeConversationID == id {
            // Discard any buffered delta and draft before deleting files so pending flushes cannot recreate files.
            deltaFlushTask?.cancel()
            deltaFlushTask = nil
            draftSaveTask?.cancel()
            draftSaveTask = nil
            bufferedDeltaText = ""
            bufferedDeltaKey = nil
            bufferedDeltaProvider = nil
            dirtyStreamedItemID = nil
        }
        conversations.removeAll { $0.id == id }
        store.deleteConversation(id: id)
        store.saveConversations(conversations)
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
        store.saveConversations(conversations)
    }

    func togglePinConversation(id: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].isPinned.toggle()
        conversations.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.updatedAt > rhs.updatedAt
        }
        store.saveConversations(conversations)
    }

    func clearConversationMessages(id: String) {
        if id == activeConversationID {
            conversationTransitionGeneration += 1
            let transitionToken = conversationTransitionGeneration
            Task {
                deltaFlushTask?.cancel()
                deltaFlushTask = nil
                bufferedDeltaText = ""
                dirtyStreamedItemID = nil
                await teardownDriver()
                guard transitionToken == conversationTransitionGeneration else { return }
                items = []
                hasOlderMessages = false
                activeNativeSessionID = nil
                turnGenUIItemID = nil
                turnPlanPreviewItemID = nil
                composerSelectedSlash = nil
                composerSelectedContexts = []
                pendingLead = ""
                clearQueuedMessages()
                inFlightMessage = ""
                lastRateLimitReset = nil
                activePlanSteps = []
                activeStepSummary = nil
                turnStartedAt = nil
                lastTimeAnchorSentAt = nil
                isStuck = false
                phase = .idle
                store.saveItems([], conversationID: id)
                store.clearConversationArtifacts(id: id)
                if let idx = conversations.firstIndex(where: { $0.id == id }) {
                    conversations[idx].nativeSessionID = nil
                    conversations[idx].lastPreview = ""
                    conversations[idx].updatedAt = Date()
                    store.saveConversations(conversations)
                }
            }
        } else {
            store.saveItems([], conversationID: id)
            store.clearConversationArtifacts(id: id)
            if let idx = conversations.firstIndex(where: { $0.id == id }) {
                conversations[idx].nativeSessionID = nil
                conversations[idx].lastPreview = ""
                store.saveConversations(conversations)
            }
        }
    }

    // MARK: - Sending & Interactions

    func sendMessage(
        _ rawText: String,
        attachments: [ChatAttachmentMeta] = [],
        slashSelection: AgentComposerSlashSelection? = nil,
        contexts: [AgentContextMentionKind] = []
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
        visibleContexts: [AgentContextMentionKind],
        payloadContexts: [AgentContextMentionKind]
    ) {
        let cleanSkill = skillName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSkill = cleanSkill?.isEmpty == false
        guard !text.isEmpty || !attachments.isEmpty || hasSkill else { return }

        activeLimitWaitDueAt = nil
        limitOrchestrator.clearWait(for: activeConversationID)
        authRequiredProvider = nil
        rateLimitFallbackProvider = nil
        statusBanner = nil
        isStuck = false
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
            let titleSeed = visibleBubbleOverride ?? (text.isEmpty ? (cleanSkill ?? attachments.first?.name ?? Strings.AgentChat.newConversation) : text)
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
        let withContext = contextBlock.isEmpty ? combinedLead : "\(contextBlock)\n\n\(combinedLead)"
        let cliPayload = Self.composePromptWithAttachments(text: withContext, attachments: attachments)

        Task {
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
        contexts: [AgentContextMentionKind] = []
    ) {
        let trimmedArgs = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "clear", "new", "reset":
            createNewConversation()
        case "today", "schedule", "day":
            let merged = Self.mergedContexts([.today], with: contexts)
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
            let merged = Self.mergedContexts([.today, .inbox], with: contexts)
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
            let merged = Self.mergedContexts([.inbox], with: contexts)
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
            var bubbleParts: [String] = ["/summary"]
            if !contexts.isEmpty {
                bubbleParts.append(contexts.map { "@\($0.displayTitle)" }.joined(separator: " "))
            }
            if !trimmedArgs.isEmpty {
                bubbleParts.append(trimmedArgs)
            }
            let bubble = bubbleParts.joined(separator: " ")
            let historyEntry = trimmedArgs.isEmpty ? "/summary" : "/summary \(trimmedArgs)"
            let prompt = Self.buildSummaryQAPrompt(userInstruction: trimmedArgs)
            let payloadContexts = Self.mergedContexts(contexts, with: [.today, .inbox])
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
        _ primary: [AgentContextMentionKind],
        with secondary: [AgentContextMentionKind]
    ) -> [AgentContextMentionKind] {
        var out: [AgentContextMentionKind] = []
        for ctx in primary + secondary where !out.contains(ctx) {
            out.append(ctx)
        }
        return out
    }

    nonisolated static func buildSummaryQAPrompt(userInstruction: String) -> String {
        let trimmedInstruction = userInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines: [String] = [
            "[Margin Built-in Command: /summary — Conversation Q&A Notes Preview]",
            "Summarize the conversation above into concise Q&A notes to be saved into the corresponding Margin task (time blocks share their linked task's notes) or calendar event.",
            "Strict rules:",
            "1. Format as clean Q&A pairs (`Q:` / `A:`) in the same language as the conversation above. Group related follow-ups into clear, non-redundant Q&A items rather than mirroring every single turn.",
            "2. Keep every `A` highly concise and distilled (core conclusions, key facts, decisions, or 1–3 short bullet takeaways). NEVER copy-paste long passages, verbose explanations, or original replies verbatim.",
            "3. Identify the corresponding Margin task or calendar event discussed above (prioritizing the user's extra instruction below if provided). Use `\"$MARGINCTL_BIN\"` (`tasks list --json`, `events list --json`, `blocks list --json`, and `tasks get <id> --json` / `events get <id> --json`) to find the exact matching item and inspect its full existing `notes`.",
            "4. PREVIEW ONLY — DO NOT WRITE YET: Do NOT call `tasks update`, `events update`, `tasks create`, `events create`, or `plan apply` in this turn. Output:",
            "   - The matched target item (task or calendar event title, plus whether the Q&A will be appended to existing notes without losing old content or written into empty notes). If no single item clearly matches, list the top candidate(s) or offer creating a new task and ask the user to choose.",
            "   - The complete concise Q&A preview ready to be saved as notes.",
            "   - Ask the user to confirm before saving. Optionally include a `margin-ui` `actions` widget with 2–3 short follow-up pills in the conversation language (e.g. confirm save to notes, make answers even shorter, choose another item).",
            "5. Only after the user confirms in a later turn, preserve any existing `notes` by appending the confirmed Q&A cleanly (unless the user explicitly asks to overwrite), update via `\"$MARGINCTL_BIN\" tasks update <id> --input - --json` or `events update <id> --input - --json` with `{\"notes\":\"...\"}`, and report the returned `operationId`."
        ]
        if !trimmedInstruction.isEmpty {
            lines.append("User extra instruction / target preference: \(trimmedInstruction)")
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
        clearQueuedMessages()
        if let driver = activeDriver {
            Task {
                await driver.interrupt()
            }
        }
    }

    func forceResetSession() {
        clearQueuedMessages()
        conversationTransitionGeneration += 1
        let transitionToken = conversationTransitionGeneration
        Task {
            await teardownDriver()
            guard transitionToken == conversationTransitionGeneration else { return }
            phase = .idle
            turnStartedAt = nil
            activeStepSummary = nil
            thinkingStartedAt = nil
            activePlanSteps = []
            lastRateLimitReset = nil
            isStuck = false
            appendNote(Strings.AgentChat.stoppedAndReset)
        }
    }

    func refreshQuotaIfNeeded(force: Bool = false) {
        let now = Date()
        if !force, now.timeIntervalSince(lastQuotaRefreshAt) < 180, !quotaByProvider.isEmpty {
            return
        }
        guard quotaFetchTask == nil else { return }
        let clis = discoveredCLIs
        guard !clis.isEmpty else { return }
        let service = quotaService
        isFetchingQuota = true
        lastQuotaRefreshAt = now
        quotaFetchTask = Task { [weak self] in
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
                    self.quotaByProvider[kind] = quota
                }
                self.isFetchingQuota = false
                self.quotaFetchTask = nil
            }
        }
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
                pendingSwitchBanner = nil
            }
            selectTune(model: targetModel, effort: targetEffort)
            return
        }

        if isBusy {
            let previousPendingProvider = pendingSwitchAfterTurn?.provider
            pendingSwitchAfterTurn = (target, targetModel, targetEffort, autoContinue)
            pendingSwitchBanner = Strings.AgentChat.pendingSwitchNote(target.displayName)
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
                pendingSwitchBanner = Strings.AgentChat.pendingRetuneNote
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
        rateLimitFallbackProvider = nil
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
        pendingSwitchAfterTurn = nil
        pendingSwitchBanner = nil
        rateLimitFallbackProvider = nil
        lastRateLimitReset = nil
        authRequiredProvider = nil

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
        idleDriverTask?.cancel()
        idleDriverTask = nil
        driverIdleSince = nil
        driverGeneration += 1
        driverEventTask?.cancel()
        driverEventTask = nil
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

    private func dispatchToDriver(_ text: String) async {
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
        guard let driver = activeDriver else { return }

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
            phase = .error
            appendNote(AgentErrorTranslator.friendlyMessage(raw: error.localizedDescription, agentName: selectedProvider.displayName))
        }
    }

    private func bootDriver() async -> Bool {
        guard !isBootingDriver else { return false }
        isBootingDriver = true
        defer { isBootingDriver = false }

        let expectedConvID = activeConversationID
        let expectedTransition = conversationTransitionGeneration
        let expectedProvider = selectedProvider

        // Mark warming synchronously before any `await` so concurrent sends queue instead of double-booting.
        phase = .warming
        turnStartedAt = turnStartedAt ?? Date()
        statusBanner = Strings.AgentChat.startingAgent(expectedProvider.displayName)
        activeStepSummary = statusBanner
        quietSeconds = 0
        holdUntil = Date.distantPast

        let resolvedPATH = await ShellPathResolver.shared.resolvedPATH()
        guard activeConversationID == expectedConvID,
              conversationTransitionGeneration == expectedTransition,
              selectedProvider == expectedProvider else {
            return false
        }

        let executablePath: String
        if let cli = discoveredCLIs.first(where: { $0.kind == expectedProvider }) {
            executablePath = cli.executablePath
        } else if let direct = AgentEnvironmentBuilder.findExecutable(
            for: expectedProvider,
            in: resolvedPATH
        ) {
            executablePath = direct
            refreshInstalledCLIs()
        } else if driverFactory != nil {
            executablePath = ""
        } else {
            statusBanner = nil
            activeStepSummary = nil
            appendNote(Strings.AgentChat.cliNotInstalled(expectedProvider.displayName))
            phase = .error
            return false
        }

        let bridgeContext = await toolBridge.prepareContext()
        guard activeConversationID == expectedConvID,
              conversationTransitionGeneration == expectedTransition,
              selectedProvider == expectedProvider else {
            return false
        }

        let env = AgentEnvironmentBuilder.build(
            resolvedPATH: resolvedPATH,
            extra: bridgeContext.environmentExtras
        )

        var effectiveModel = selectedModel
        var effectiveEffort = selectedEffort
        if expectedProvider == .antigravity {
            if effectiveModel.isEmpty,
               let fallback = Self.resolveAntigravityFallbackModel(from: availableModels) {
                effectiveModel = fallback.model
                if effectiveEffort.isEmpty {
                    effectiveEffort = fallback.effort
                }
            }
            if !effectiveModel.isEmpty {
                let supported = availableModels.first(where: { $0.id == effectiveModel })?.efforts ?? []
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
            resumeSessionID: activeNativeSessionID,
            model: effectiveModel.isEmpty ? nil : effectiveModel,
            effort: effectiveEffort.isEmpty ? nil : effectiveEffort,
            askBeforeAct: askBeforeAct,
            systemNotes: bridgeContext.systemNotes
        )

        let driver: any AgentDriver
        if let driverFactory {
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

        driverGeneration += 1
        let generation = driverGeneration
        activeDriver = driver

        driverEventTask?.cancel()
        driverEventTask = Task { [weak self] in
            for await event in driver.events {
                guard !Task.isCancelled else { break }
                await self?.handleDriverEvent(event, generation: generation)
            }
        }

        do {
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
            guard generation == driverGeneration,
                  activeConversationID == expectedConvID,
                  conversationTransitionGeneration == expectedTransition else {
                await driver.close()
                return false
            }
            statusBanner = nil
            if phase == .warming {
                phase = .idle
            }
            syncIdleDriverTimer()
            return true
        } catch {
            // If conversation or generation changed while booting, discard silently.
            guard generation == driverGeneration,
                  activeConversationID == expectedConvID,
                  conversationTransitionGeneration == expectedTransition else {
                await driver.close()
                return false
            }

            // If resuming an expired session failed at boot, retry once cleanly with a fresh session + recap.
            if activeNativeSessionID != nil,
               AgentErrorTranslator.isSessionLost(error.localizedDescription) {
                activeNativeSessionID = nil
                updateActiveConversationMeta()
                pendingLead = AgentTranscriptStore.buildRecoveryRecap(items: items)
                await teardownDriver()
                isBootingDriver = false
                return await bootDriver()
            }

            await teardownDriver()
            statusBanner = nil
            phase = .error
            let kind = AgentErrorTranslator.classify(error.localizedDescription)
            if kind == .authRequired {
                authRequiredProvider = expectedProvider
            }
            appendNote(AgentErrorTranslator.friendlyMessage(raw: error.localizedDescription, kind: kind, agentName: expectedProvider.displayName))
            return false
        }
    }

    private func teardownDriver() async {
        flushAndPersistStreamedItem()
        idleDriverTask?.cancel()
        idleDriverTask = nil
        driverIdleSince = nil
        driverGeneration += 1
        driverEventTask?.cancel()
        driverEventTask = nil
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
        if isStuck { isStuck = false }

        switch event {
        case .nativeSessionID(let sid):
            activeNativeSessionID = sid
            updateActiveConversationMeta()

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
            statusBanner = Strings.AgentChat.retryingNote

        case .freshFallback:
            activeNativeSessionID = nil
            updateActiveConversationMeta()
            if pendingLead.isEmpty {
                pendingLead = AgentTranscriptStore.buildRecoveryRecap(items: items)
            }

        case .aiText(let text, let append, let key):
            inFlightMessage = ""
            recoveryAttemptedThisTurn = false
            statusBanner = nil
            activeStepSummary = nil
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
            activeStepSummary = Strings.AgentChat.thinking
            if append {
                bufferDelta(text, key: key, provider: selectedProvider, isThinking: true)
            } else {
                flushAndPersistStreamedItem()
                let item = ChatMessageItem.thinking(text, key: key, provider: selectedProvider)
                items.append(item)
                persistItem(item)
            }

        case .planUpdate(let steps):
            activePlanSteps = steps

        case .toolUse(let label):
            let update = ToolStepUpdate(id: UUID().uuidString, title: label, status: .completed)
            applyToolStep(update)

        case .toolStep(let update):
            applyToolStep(update)

        case .ask(let card):
            flushAndPersistStreamedItem()
            let item = ChatMessageItem.ask(card, provider: selectedProvider)
            items.append(item)
            phase = .asking
            persistItem(item)

        case .askResolved(let id):
            markAskResolved(id: id)
            if phase == .asking, !hasPendingAsks {
                phase = .running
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

            if nextPhase == .running {
                if turnStartedAt == nil { turnStartedAt = Date() }
            } else {
                statusBanner = nil
                activeStepSummary = nil
                turnStartedAt = nil
                finalizeActiveThinkingDuration()
                holdUntil = Date.distantPast
                resolveAllOpenAsks()
                if nextPhase == .done {
                    inFlightMessage = ""
                    recoveryAttemptedThisTurn = false
                    activePlanSteps = []
                    lastRateLimitReset = nil
                    limitOrchestrator.recordTurnSuccess(for: activeConversationID)
                }
            }

            if nextPhase == .error, let errorText {
                let kind = knownKind ?? AgentErrorTranslator.classify(errorText)
                if kind == .authRequired {
                    authRequiredProvider = selectedProvider
                }
                let capturedReset = lastRateLimitReset
                lastRateLimitReset = nil
                if kind == .rateLimit {
                    rateLimitFallbackProvider = discoveredCLIs.first(where: { $0.kind != selectedProvider })?.kind
                    let convID = activeConversationID
                    let curProvider = selectedProvider
                    let curModel = selectedModel
                    let mode = limitMode
                    let fallbacks = limitFallbacks
                    let clis = discoveredCLIs
                    let qService = quotaService
                    Task { [weak self] in
                        guard let self else { return }
                        let decision = await self.limitOrchestrator.handleRateLimit(
                            conversationID: convID,
                            currentProvider: curProvider,
                            currentModel: curModel,
                            resetAt: capturedReset,
                            mode: mode,
                            fallbacks: fallbacks,
                            discoveredCLIs: clis,
                            quotaService: qService
                        )
                        guard convID == self.activeConversationID else { return }
                        switch decision {
                        case .stopped:
                            self.activeLimitWaitDueAt = nil
                        case .waitingUntil(let dueAt):
                            self.activeLimitWaitDueAt = dueAt
                        case .switchTo(let spec):
                            self.activeLimitWaitDueAt = nil
                            let targetLabel = spec.model.isEmpty ? spec.provider.displayName : "\(spec.provider.displayName) · \(spec.model)"
                            self.appendNote(Strings.AgentChat.limitAutoSwitched(targetLabel))
                            self.selectProvider(spec.provider, model: spec.model, effort: spec.effort, autoContinue: true)
                        }
                    }
                }
                let friendly = AgentErrorTranslator.friendlyMessage(
                    raw: errorText,
                    kind: kind,
                    agentName: selectedProvider.displayName,
                    resetAt: capturedReset
                )
                appendNote(friendly)
            }

            phase = hasPendingAsks && nextPhase != .gone ? .asking : nextPhase
            persistDirtyStreamedItem()
            updateActiveConversationMeta()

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
                    pendingSwitchBanner = nil
                    await teardownDriver()
                }
                if !queuedMessages.isEmpty {
                    let combined = queuedMessages.joined(separator: "\n\n")
                    clearQueuedMessages()
                    await dispatchToDriver(combined)
                }
            }

        case .exited(let errorText):
            flushAndPersistStreamedItem()
            finalizeActiveThinkingDuration()
            idleDriverTask?.cancel()
            idleDriverTask = nil
            driverIdleSince = nil
            activeDriver = nil
            toolBridge.stop()
            statusBanner = nil
            activeStepSummary = nil
            turnStartedAt = nil
            resolveAllOpenAsks()
            if let errorText, !errorText.isEmpty {
                let kind = AgentErrorTranslator.classify(errorText)
                if kind == .authRequired {
                    authRequiredProvider = selectedProvider
                }
                appendNote(AgentErrorTranslator.friendlyMessage(raw: errorText, kind: kind, agentName: selectedProvider.displayName))
            }
            phase = .idle
            persistDirtyStreamedItem()
            updateActiveConversationMeta()
        }
    }

    // MARK: - Streaming Batching (40ms)

    private func finalizeActiveThinkingDuration() {
        guard let started = thinkingStartedAt else { return }
        thinkingStartedAt = nil
        let elapsed = max(0, Date().timeIntervalSince(started))
        if let idx = items.lastIndex(where: { $0.kind == .thinking && $0.thinkingDurationSeconds == nil }) {
            items[idx].thinkingDurationSeconds = elapsed
            persistItem(items[idx])
        }
    }

    private func applyToolStep(_ update: ToolStepUpdate) {
        flushAndPersistStreamedItem()
        finalizeActiveThinkingDuration()
        inFlightMessage = ""
        recoveryAttemptedThisTurn = false
        if update.status == .running {
            activeStepSummary = Strings.AgentChat.runningStepPrefix(update.title)
        } else {
            activeStepSummary = nil
        }
        let now = Date()
        if var last = items.last, last.kind == .tools {
            if let existingIdx = last.toolSteps.firstIndex(where: { $0.id == update.id }) {
                last.toolSteps[existingIdx].title = update.title
                if let detail = update.detail, !detail.isEmpty {
                    last.toolSteps[existingIdx].detail = detail
                }
                last.toolSteps[existingIdx].status = update.status
                if let summary = update.outputSummary, !summary.isEmpty {
                    last.toolSteps[existingIdx].outputSummary = summary
                }
                if update.status != .running, last.toolSteps[existingIdx].finishedAt == nil {
                    last.toolSteps[existingIdx].finishedAt = now
                }
                if existingIdx < last.toolLabels.count {
                    last.toolLabels[existingIdx] = update.title
                }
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
            persistItem(updated)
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

        guard deltaFlushTask == nil else { return }
        deltaFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            guard !Task.isCancelled else { return }
            self?.flushBufferedDelta()
        }
    }

    private func flushBufferedDelta() {
        deltaFlushTask?.cancel()
        deltaFlushTask = nil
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
        guard let dirtyID = dirtyStreamedItemID else { return }
        dirtyStreamedItemID = nil
        if let item = items.last(where: { $0.id == dirtyID }) {
            persistItem(item)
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
            selectedEffort = supported.contains("high") ? "high" : (supported.first ?? "")
        }
    }

    private func updateConversationTitle(from text: String) {
        let cleaned = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let title = cleaned.count > 26 ? String(cleaned.prefix(25)) + "…" : cleaned
        if let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) {
            conversations[idx].title = title
            conversations[idx].updatedAt = Date()
            store.saveConversations(conversations)
        }
    }

    private func updateActiveConversationMeta() {
        if let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) {
            conversations[idx].provider = selectedProvider
            conversations[idx].model = selectedModel
            conversations[idx].effort = selectedEffort
            conversations[idx].nativeSessionID = activeNativeSessionID
            conversations[idx].updatedAt = Date()
            store.saveConversations(conversations)
        }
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

    private func persistItem(_ item: ChatMessageItem) {
        guard !activeConversationID.isEmpty else { return }
        store.appendItem(item, conversationID: activeConversationID)
        if item.kind == .user || item.kind == .assistant {
            let preview = Self.plainPreview(from: item.text)
            if !preview.isEmpty,
               let idx = conversations.firstIndex(where: { $0.id == activeConversationID }) {
                conversations[idx].lastPreview = preview
            }
        }
        updateActiveConversationMeta()
    }

    private func persistCurrentItems() {
        guard !activeConversationID.isEmpty else { return }
        store.saveItems(items, conversationID: activeConversationID)
        updateActiveConversationMeta()
    }

    // MARK: - Sleep-Aware Watchdog

    private func installWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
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
            idleDriverTask?.cancel()
            idleDriverTask = nil
            driverIdleSince = nil
            return
        }

        let timeout = isPanelVisible ? idleDriverTimeoutWhileOpen : idleDriverTimeoutWhileCollapsed
        guard timeout > 0 else {
            idleDriverTask?.cancel()
            idleDriverTask = nil
            return
        }

        let now = Date()
        let idleStart = driverIdleSince ?? now
        driverIdleSince = idleStart
        let remaining = max(0, timeout - now.timeIntervalSince(idleStart))
        let generation = driverGeneration

        idleDriverTask?.cancel()
        idleDriverTask = Task { [weak self] in
            if remaining > 0 {
                let nanos = UInt64(remaining * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
            guard !Task.isCancelled, let self else { return }
            guard generation == self.driverGeneration, self.isDriverEligibleForIdleTeardown else { return }
            await self.teardownDriver()
        }
    }

    private func syncWatchdogForPhase() {
        if phase == .running {
            guard watchdogTask == nil else { return }
            lastTickAt = Date()
            watchdogTask = Task { [weak self] in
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
                        self.isStuck = true
                    }
                }
            }
        } else {
            watchdogTask?.cancel()
            watchdogTask = nil
        }
    }
}
