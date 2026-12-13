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

    private let comment: Comment
    private let sourceLocation: SourceLocation

    // A serial queue is async-safe and keeps all fulfillment bookkeeping atomic.
    private let queue = DispatchQueue(label: "margin.test.expectation")
    private var sleep: Task<(), Error>?
    private var confirm: Confirmation?
    private var fulfillmentCount = 0
    private var finished = false
    var isInverted = false
    var expectedFulfillmentCount = 1

    fileprivate private(set) var fulfilledAt: Date?

    private let defaultTimeout: Duration = .seconds(2)
    private let invertedTimeout: Duration = .milliseconds(100)

    init(description: Comment, sourceLocation: SourceLocation = #_sourceLocation) {
        self.comment = description
        self.sourceLocation = sourceLocation
    }

    func fulfill() {
        let confirmation: Confirmation? = queue.sync {
            guard !finished else { return nil }
            fulfillmentCount += 1
            fulfilledAt = .now
            if !isInverted && fulfillmentCount >= expectedFulfillmentCount {
                sleep?.cancel()
            }
            return confirm
        }
        confirmation?()
    }

    fileprivate func wait() async {

        let expectedCount = isInverted ? 0 : expectedFulfillmentCount

        await confirmation(
            comment,
            expectedCount: expectedCount,
            sourceLocation: sourceLocation,
        ) { confirm in
            let initialCount = queue.sync { () -> Int in
                finished = false
                self.confirm = confirm
                return fulfillmentCount
            }
            defer {
                queue.sync {
                    finished = true
                    self.confirm = nil
                    self.sleep = nil
                }
            }

            for _ in 0..<initialCount {
                confirm()
            }

            let shouldWait = queue.sync { isInverted || fulfillmentCount < self.expectedFulfillmentCount }
            guard shouldWait else { return }

            let waitDuration = isInverted ? invertedTimeout : defaultTimeout
            let task = Task {
                try await Task.sleep(for: waitDuration)
            }
            let currentCount = queue.sync { () -> Int in
                sleep = task
                return fulfillmentCount
            }
            if isInverted || currentCount < expectedCount {
                try? await task.value
            }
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
