//  FunnelWaitClock.swift — the driver's timer for a pending `wait` action
//  (spec 2026-11-28 §8, R38–R40).
//
//  The machine pauses a chain at `wait { ms }` and emits
//  `FunnelEffect.wait(token, ms)`; the SDK — never the host app — keeps the
//  time and hands the token back through `waitElapsed(token)`, which runs
//  the rest of the chain. The rules, identical in sdk-kotlin and the web
//  runner:
//    - one pending wait at a time (the judge keeps waits to chains a
//      visitor's tap starts); a new one replaces the old;
//    - a WALL-CLOCK deadline: time spent in the background counts, but
//      nothing fires there — on return the continuation runs at once if the
//      deadline has passed, otherwise after the time left;
//    - leaving the page (any way) and dismissing or closing the funnel
//      cancel it: nothing after a cancelled wait runs. A stale token that
//      slips through anyway is refused by the session.

import Foundation

/// One pending wait's timer. `@unchecked Sendable` for the same reason as
/// `AutoAdvanceClock`: its closure reaches it from a `Task`, and every
/// touch of its state happens on the main thread.
final class FunnelWaitClock: @unchecked Sendable {
    private let scheduler: AutoAdvanceScheduling
    private let now: () -> Date
    private let elapsed: (UInt32) -> Void

    /// The pending wait: its token and wall-clock deadline.
    private var pending: (token: UInt32, deadline: Date)?
    private var timer: AutoAdvanceTimer?
    /// Bumped on every arm and cancel, so a timer already past its sleep
    /// when the wait was replaced or cancelled fires nothing.
    private var generation: UInt64 = 0
    private var backgrounded = false

    private static let millisecondsPerSecond = 1000.0

    init(
        scheduler: AutoAdvanceScheduling, now: @escaping () -> Date = Date.init,
        elapsed: @escaping (UInt32) -> Void
    ) {
        self.scheduler = scheduler
        self.now = now
        self.elapsed = elapsed
    }

    deinit {
        timer?.cancel()
    }

    /// The token of the wait still pending, nil for none.
    var pendingToken: UInt32? { pending?.token }

    /// A `FunnelEffect.wait` arrived: runs `elapsed(token)` `ms` from now
    /// (wall clock), replacing any wait still pending.
    func start(token: UInt32, ms: UInt32) {
        pending = (token, now().addingTimeInterval(Double(ms) / Self.millisecondsPerSecond))
        arm()
    }

    /// The page changed, or the funnel was dismissed or closed.
    func cancel() {
        pending = nil
        disarm()
    }

    /// The app went to the background: nothing fires until it returns.
    func enterBackground() {
        backgrounded = true
        disarm()
    }

    /// The app is back: a deadline already past fires now, otherwise the
    /// rest of the wait runs.
    func enterForeground() {
        backgrounded = false
        arm()
    }

    private func disarm() {
        generation &+= 1
        timer?.cancel()
        timer = nil
    }

    private func arm() {
        disarm()
        guard let pending, !backgrounded else { return }
        let left = pending.deadline.timeIntervalSince(now())
        guard left > 0 else { return fire(generation) }
        let armed = generation
        timer = scheduler.schedule(afterMilliseconds: Int((left * Self.millisecondsPerSecond).rounded())) {
            [weak self] in
            self?.fire(armed)
        }
    }

    private func fire(_ armed: UInt64) {
        guard armed == generation, let token = pending?.token else { return }
        // Consumed before it runs: the continuation may emit the next wait.
        pending = nil
        disarm()
        elapsed(token)
    }
}
