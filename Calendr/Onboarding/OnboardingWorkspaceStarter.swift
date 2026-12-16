import Foundation

/// Follows actual operations in Margin. It never creates, edits or starts them.
struct OnboardingWorkspaceStarter: Equatable {
    static let guideTopics = ["capture", "schedule", "adjust", "focus", "statistics"]
    static let captureEntries = ["workspace", "edge", "quick", "menubar"]

    enum Step: Equatable {
        case capture
        case schedule(taskID: UUID, title: String)
        case adjust(blockID: UUID)
        case focus
        case statistics
    }

    // Retain only steps reached through verified user actions. Moving the
    // cursor does not undo any action or require the user to repeat it.
    private var history: [Step] = []
    private var position = 0
    var step: Step? { history.indices.contains(position) ? history[position] : nil }
    var nextRecordedStep: Step? { history.indices.contains(position + 1) ? history[position + 1] : nil }

    @discardableResult
    mutating func begin() -> Bool {
        guard step == nil else { return false }
        history = [.capture]
        position = 0
        return true
    }

    @discardableResult
    mutating func didCapture(id: UUID, title: String) -> Bool {
        guard step == .capture else { return false }
        advance(to: .schedule(taskID: id, title: title))
        return true
    }

    @discardableResult
    mutating func didSchedule(_ saved: [WorkspaceTimeBlockItem]) -> Bool {
        guard case .schedule(let id, _) = step, let block = saved.first(where: { $0.taskId == id }) else { return false }
        advance(to: .adjust(blockID: block.id))
        return true
    }

    @discardableResult
    mutating func didResize(blockID: UUID) -> Bool {
        guard step == .adjust(blockID: blockID) else { return false }
        advance(to: .focus)
        return true
    }

    @discardableResult
    mutating func didStartFocusFromControl() -> Bool {
        guard step == .focus else { return false }
        advance(to: .statistics)
        return true
    }

    @discardableResult
    mutating func didOpenStatistics() -> Bool {
        guard step == .statistics else { return false }
        return stop()
    }

    @discardableResult
    mutating func goBack() -> Bool {
        guard position > 0 else { return false }
        position -= 1
        return true
    }

    @discardableResult
    mutating func continueReview() -> Bool {
        guard nextRecordedStep != nil else { return false }
        position += 1
        return true
    }

    /// Return only far enough to find a real target the user can work with.
    /// No task or block is recreated, and later steps already done may finish
    /// as long as the user has not returned to a missing action.
    mutating func recoverUnavailableTarget(
        taskExists: (UUID) -> Bool, blockExists: (UUID) -> Bool
    ) -> Bool {
        switch step {
        case .capture:
            guard case .schedule(let taskID, _) = nextRecordedStep, !taskExists(taskID) else { return false }
            discardRecordedFuture()
        case .schedule(let taskID, _):
            if !taskExists(taskID) {
                goBack()
                discardRecordedFuture()
            } else if case .adjust(let blockID) = nextRecordedStep, !blockExists(blockID) {
                discardRecordedFuture()
            } else {
                return false
            }
        case .adjust(let blockID):
            guard !blockExists(blockID) else { return false }
            goBack()
            discardRecordedFuture()
            _ = recoverUnavailableTarget(taskExists: taskExists, blockExists: blockExists)
        default:
            return false
        }
        return true
    }

    /// A deliberate new action while reviewing replaces only the guide's
    /// evidence for later steps, never the original persisted task/block.
    private mutating func advance(to next: Step) {
        if nextRecordedStep != next {
            discardRecordedFuture()
            history.append(next)
        }
        position += 1
    }

    mutating func discardRecordedFuture() {
        guard nextRecordedStep != nil else { return }
        history.removeSubrange((position + 1)...)
    }

    @discardableResult
    mutating func stop() -> Bool {
        guard step != nil else { return false }
        history.removeAll()
        position = 0
        return true
    }
}
