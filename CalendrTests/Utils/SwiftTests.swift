//
//  SwiftTests.swift
//  Calendr
//
//  Created by Paker on 24/06/2026.
//

import Foundation
import Testing

class Expectation: CustomStringConvertible {

    var description: String { comment.description }

    var isInverted = false
    var expectedFulfillmentCount = 1

    private let comment: Comment
    private let sourceLocation: SourceLocation

    private let lock = NSLock()
    private var sleep: Task<(), Error>?
    private var confirm: Confirmation?
    private var fulfillmentCount = 0
    private var finished = false

    fileprivate var fulfilledAt: Date?

    private let defaultTimeout: Duration = .seconds(2)
    private let invertedTimeout: Duration = .milliseconds(100)

    init(description: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        self.comment = description
        self.sourceLocation = sourceLocation
    }

    func fulfill() {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        fulfillmentCount += 1
        let shouldCancel = !isInverted && fulfillmentCount >= expectedFulfillmentCount
        let task = sleep
        let confirmation = confirm
        fulfilledAt = .now
        lock.unlock()
        if shouldCancel { task?.cancel() }
        confirmation?()
    }

    fileprivate func wait() async {

        let expectedCount = isInverted ? 0 : expectedFulfillmentCount

        await confirmation(
            comment,
            expectedCount: expectedCount,
            sourceLocation: sourceLocation,
        ) { confirm in
            let initialCount: Int
            lock.lock()
            finished = false
            self.confirm = confirm
            initialCount = fulfillmentCount
            lock.unlock()
            defer {
                lock.lock()
                finished = true
                self.confirm = nil
                self.sleep = nil
                lock.unlock()
            }

            for _ in 0..<initialCount {
                confirm()
            }

            lock.lock()
            let shouldWait = isInverted || fulfillmentCount < expectedFulfillmentCount
            lock.unlock()
            guard shouldWait else { return }

            let waitDuration = isInverted ? invertedTimeout : defaultTimeout
            let task = Task {
                try await Task.sleep(for: waitDuration)
            }
            lock.lock()
            self.sleep = task
            let currentCount = fulfillmentCount
            lock.unlock()
            if isInverted || currentCount < expectedCount {
                try? await task.value
            }
            lock.lock()
            sleep = nil
            lock.unlock()
        }
    }
}

typealias expectation = Expectation

func fulfillment(
    of expectations: [Expectation],
    enforceOrder: Bool = false,
    sourceLocation: SourceLocation = #_sourceLocation
) async {

    await withTaskGroup { group in
        for expectation in expectations {
            group.addTask {
                await expectation.wait()
            }
        }
    }
    guard enforceOrder else { return }

    var previous: Expectation?

    for expectation in expectations {
        guard let fulfilledAt = expectation.fulfilledAt else { continue }

        if let previous, fulfilledAt < previous.fulfilledAt ?? .distantPast {
            Issue.record(
                "Expectation '\(expectation)' fulfilled before '\(previous)'",
                sourceLocation: sourceLocation
            )
        }
        previous = expectation
    }
}
