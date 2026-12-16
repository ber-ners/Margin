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
    private var waiter: ExpectationWaiter?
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
        let wake: (() -> Void)? = queue.sync {
            guard !finished else { return nil }
            fulfillmentCount += 1
            fulfilledAt = .now
            return waiter?.record(shouldWake: !isInverted && fulfillmentCount >= expectedFulfillmentCount)
        }
        // Cancellation can wake the awaiting task immediately. Do it outside
        // the bookkeeping queue and only after the confirmation was recorded.
        wake?()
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
                waiter = ExpectationWaiter(confirm: { confirm() })
                return fulfillmentCount
            }
            defer {
                queue.sync {
                    finished = true
                    waiter = nil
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
                waiter?.wake = { task.cancel() }
                return fulfillmentCount
            }
            if isInverted || currentCount < expectedCount {
                try? await task.value
            } else {
                task.cancel()
            }
        }
    }
}

/// The waiter may be woken only after Swift Testing has counted this callback.
private struct ExpectationWaiter {
    let confirm: () -> Void
    var wake: (() -> Void)?

    func record(shouldWake: Bool) -> (() -> Void)? {
        confirm()
        return shouldWake ? wake : nil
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

struct ExpectationDeliveryTests {

    @Test func recordsConfirmationBeforeMakingWakeAvailable() throws {
        var recorded = 0
        var wakes = 0
        let waiter = ExpectationWaiter(confirm: { recorded += 1 }, wake: {
            #expect(recorded == 1)
            wakes += 1
        })

        let wake = try #require(waiter.record(shouldWake: true))
        #expect(recorded == 1 && wakes == 0)
        wake()
        #expect(wakes == 1)
    }

    @Test func recordsIntermediateOrInvertedCallbackWithoutWaking() {
        var recorded = 0
        let waiter = ExpectationWaiter(confirm: { recorded += 1 }, wake: {
            Issue.record("Woke a waiter that should remain active")
        })

        #expect(waiter.record(shouldWake: false) == nil)
        #expect(recorded == 1)
    }

    @Test func replaysAllCallbacksDeliveredBeforeWaiting() async {
        let expected = expectation(description: "Both callbacks were already delivered")
        expected.expectedFulfillmentCount = 2
        expected.fulfill()
        expected.fulfill()

        await fulfillment(of: [expected])
    }
}
