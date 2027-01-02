//
//  PosixProcessGroup.swift
//  Calendr
//
//  Spawns CLI agent processes in their own POSIX process group (pgid == pid)
//  via posix_spawn, continuously drains stdout/stderr pipes to avoid 64 KB
//  pipe deadlocks, tracks active PIDs on disk to reap orphans after crashes,
//  and tears down the entire process group cleanly on exit or app termination.
//  Public macOS APIs only (Darwin + Foundation).
//

import Darwin
import Foundation

struct TrackedAgentProcess: Codable, Equatable, Sendable {
    let pid: Int32
    let command: String
    let startedAt: TimeInterval
}

final class AgentPidRegistry: @unchecked Sendable {
    static let shared = AgentPidRegistry(
        fileURL: BuildConfig.dataRootURL
            .appendingPathComponent("agent-chat", isDirectory: true)
            .appendingPathComponent("agent-pids.json")
    )

    private let fileURL: URL
    private let lock = NSLock()
    private var live: [Int32: TrackedAgentProcess] = [:]

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func register(pid: Int32, command: String, now: Date = Date()) {
        guard pid > 1 else { return }
        lock.withLock {
            live[pid] = TrackedAgentProcess(pid: pid, command: command, startedAt: now.timeIntervalSince1970)
            persistLocked()
        }
    }

    func unregister(pid: Int32) {
        lock.withLock {
            if live.removeValue(forKey: pid) != nil {
                persistLocked()
            }
        }
    }

    /// Reaps any stale process groups recorded from a previous crashed session
    /// after verifying command name and process start time to guard against PID reuse.
    @discardableResult
    func reapStaleProcesses() -> Int {
        let previous: [String: TrackedAgentProcess]
        do {
            let data = try Data(contentsOf: fileURL)
            previous = try JSONDecoder().decode([String: TrackedAgentProcess].self, from: data)
        } catch {
            return 0
        }

        var reaped = 0
        for (_, entry) in previous where entry.pid > 1 {
            guard Self.matchesRecordedProcess(entry) else { continue }
            if Self.killProcessGroup(entry.pid, signal: SIGKILL) {
                reaped += 1
            }
        }

        lock.withLock {
            persistLocked()
        }
        return reaped
    }

    /// Synchronously terminates every active agent process group (called on app termination).
    func killAllSync() {
        let pids: [Int32] = lock.withLock {
            let copy = Array(live.keys)
            live.removeAll()
            persistLocked()
            return copy
        }
        for pid in pids {
            _ = Self.killProcessGroup(pid, signal: SIGTERM)
        }
        if !pids.isEmpty {
            usleep(120_000)
            for pid in pids {
                _ = Self.killProcessGroup(pid, signal: SIGKILL)
            }
        }
    }

    @discardableResult
    static func killProcessGroup(_ pid: Int32, signal: Int32) -> Bool {
        guard pid > 1 else { return false }
        if Darwin.kill(-pid, signal) == 0 {
            return true
        }
        return Darwin.kill(pid, signal) == 0
    }

    private func persistLocked() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dict = Dictionary(uniqueKeysWithValues: live.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(dict) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private static func matchesRecordedProcess(_ entry: TrackedAgentProcess) -> Bool {
        // Verify process exists and its start time matches within 60 seconds via sysctl.
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, entry.pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        let status = mib.withUnsafeMutableBufferPointer { ptr in
            sysctl(ptr.baseAddress, 4, &info, &size, nil, 0)
        }
        guard status == 0, size > 0 else { return false }

        let startSec = TimeInterval(info.kp_proc.p_starttime.tv_sec)
        if abs(startSec - entry.startedAt) > 60 {
            return false
        }

        let expectedBase = (entry.command as NSString).lastPathComponent.lowercased()
        guard !expectedBase.isEmpty else { return false }
        let procName = withUnsafePointer(to: &info.kp_proc.p_comm) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) {
                String(cString: $0).lowercased()
            }
        }
        // Node/script-backed CLIs (e.g. claude/codex) may appear as "node" or their binary name.
        if !procName.isEmpty && (procName.contains(expectedBase) || expectedBase.hasPrefix(procName)) {
            return true
        }
        if let fullCmd = Self.commandLine(pid: entry.pid)?.lowercased() {
            return fullCmd.contains(expectedBase)
        }
        return false
    }

    private static func commandLine(pid: Int32) -> String? {
        guard let output = PosixBoundedCommand.run(
            executablePath: "/bin/ps",
            arguments: ["-o", "command=", "-p", String(pid)],
            timeoutSeconds: 2.0,
            maxStdoutBytes: 64 * 1024
        ), output.exitCode == 0 else {
            return nil
        }
        let text = String(decoding: output.stdout, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

struct BoundedCommandOutput: Sendable {
    let exitCode: Int32?
    let timedOut: Bool
    let stdout: Data
    let stderr: Data
}

/// Runs a short-lived CLI probe in its own POSIX process group (`POSIX_SPAWN_SETPGROUP`),
/// kills the entire process group (`-pid`) on timeout so orphan grandchildren never pin
/// reader threads, caps captured stdout/stderr bytes while still draining pipes, and closes
/// read descriptors strictly inside each reader's own `defer` block.
enum PosixBoundedCommand {
    static func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil,
        workingDirectory: String? = nil,
        timeoutSeconds: TimeInterval,
        maxStdoutBytes: Int = 512 * 1024,
        maxStderrBytes: Int = 128 * 1024,
        captureStderr: Bool = false
    ) -> BoundedCommandOutput? {
        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]

        guard Darwin.pipe(&outPipe) == 0 else { return nil }
        if captureStderr {
            guard Darwin.pipe(&errPipe) == 0 else {
                Darwin.close(outPipe[0])
                Darwin.close(outPipe[1])
                return nil
            }
        }

        _ = fcntl(outPipe[0], F_SETFD, FD_CLOEXEC)
        if captureStderr {
            _ = fcntl(errPipe[0], F_SETFD, FD_CLOEXEC)
        }

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], STDOUT_FILENO)
        if captureStderr {
            posix_spawn_file_actions_adddup2(&fileActions, errPipe[1], STDERR_FILENO)
        } else {
            posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)
        }
        posix_spawn_file_actions_addclose(&fileActions, outPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, outPipe[1])
        if captureStderr {
            posix_spawn_file_actions_addclose(&fileActions, errPipe[0])
            posix_spawn_file_actions_addclose(&fileActions, errPipe[1])
        }
        if let workingDirectory, !workingDirectory.isEmpty {
            _ = workingDirectory.withCString { cdir in
                posix_spawn_file_actions_addchdir_np(&fileActions, cdir)
            }
        }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        let argvStrings = [executablePath] + arguments
        let envDict = environment ?? ProcessInfo.processInfo.environment
        let envStrings = envDict.map { "\($0.key)=\($0.value)" }
        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnv = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgv { free(ptr) }
            for ptr in cEnv { free(ptr) }
        }

        var pid: pid_t = 0
        let spawnStatus = posix_spawn(&pid, executablePath, &fileActions, &attr, cArgv, cEnv)

        // Close child write ends in parent immediately.
        Darwin.close(outPipe[1])
        if captureStderr {
            Darwin.close(errPipe[1])
        }

        guard spawnStatus == 0 else {
            Darwin.close(outPipe[0])
            if captureStderr {
                Darwin.close(errPipe[0])
            }
            return nil
        }

        final class CaptureBox: @unchecked Sendable {
            let lock = NSLock()
            var stdout = Data()
            var stderr = Data()
            var rawStatus: Int32 = 0
            var exited = false
        }
        let box = CaptureBox()
        let readGroup = DispatchGroup()

        func startReader(fd: Int32, maxBytes: Int, isStderr: Bool) {
            readGroup.enter()
            DispatchQueue.global(qos: .utility).async {
                defer {
                    Darwin.close(fd)
                    readGroup.leave()
                }
                var chunk = [UInt8](repeating: 0, count: 8_192)
                while true {
                    let count = Darwin.read(fd, &chunk, chunk.count)
                    if count > 0 {
                        box.lock.withLock {
                            if isStderr {
                                let room = maxStderrBytes - box.stderr.count
                                if room > 0 {
                                    box.stderr.append(contentsOf: chunk[0..<min(count, room)])
                                }
                            } else {
                                let room = maxBytes - box.stdout.count
                                if room > 0 {
                                    box.stdout.append(contentsOf: chunk[0..<min(count, room)])
                                }
                            }
                        }
                    } else if count < 0 && errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
            }
        }

        startReader(fd: outPipe[0], maxBytes: maxStdoutBytes, isStderr: false)
        if captureStderr {
            startReader(fd: errPipe[0], maxBytes: maxStderrBytes, isStderr: true)
        }

        let exitSem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 {
                if errno == EINTR { continue }
                break
            }
            box.lock.withLock {
                box.rawStatus = status
                box.exited = true
            }
            // Group-only kill ensures any lingering grandchildren holding pipe write ends
            // cannot pin our reader threads after the leader has exited.
            _ = Darwin.kill(-pid, SIGKILL)
            exitSem.signal()
        }

        let waitResult = exitSem.wait(timeout: .now() + max(0.05, timeoutSeconds))
        if waitResult == .timedOut {
            let alreadyExited = box.lock.withLock { box.exited }
            if !alreadyExited {
                _ = Darwin.kill(-pid, SIGTERM)
                if exitSem.wait(timeout: .now() + .milliseconds(400)) == .timedOut {
                    let stillRunning = box.lock.withLock { !box.exited }
                    if stillRunning {
                        _ = Darwin.kill(-pid, SIGKILL)
                    }
                    _ = exitSem.wait(timeout: .now() + .milliseconds(500))
                }
            }
            _ = readGroup.wait(timeout: .now() + .seconds(1))
            let (out, err) = box.lock.withLock { (box.stdout, box.stderr) }
            return BoundedCommandOutput(exitCode: nil, timedOut: true, stdout: out, stderr: err)
        }

        _ = readGroup.wait(timeout: .now() + .seconds(2))
        let (status, out, err) = box.lock.withLock { (box.rawStatus, box.stdout, box.stderr) }
        let exitCode: Int32? = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : nil
        return BoundedCommandOutput(exitCode: exitCode, timedOut: false, stdout: out, stderr: err)
    }
}

/// Thread-safe bounded FIFO gate that applies backpressure to the blocking stdout reader
/// thread without ever dropping JSON-RPC responses, control frames, or exit notifications.
final class BoundedFrameQueue<Element: Sendable>: @unchecked Sendable {
    let stream: AsyncStream<Element>
    private let capacity: Int
    private let condition = NSCondition()
    private var closed = false
    private var inFlight = 0
    private let continuation: AsyncStream<Element>.Continuation

    init(capacity: Int = 2048) {
        self.capacity = max(16, capacity)
        var cont: AsyncStream<Element>.Continuation!
        self.stream = AsyncStream<Element> { cont = $0 }
        self.continuation = cont
    }

    func enqueue(_ element: Element) {
        condition.lock()
        while inFlight >= capacity && !closed {
            condition.wait()
        }
        guard !closed else {
            condition.unlock()
            return
        }
        inFlight += 1
        condition.unlock()
        continuation.yield(element)
    }

    /// Enqueues a terminal event (such as process exit) without waiting for capacity
    /// and finishes the stream immediately afterward.
    func enqueueTerminal(_ element: Element) {
        condition.lock()
        let wasClosed = closed
        closed = true
        condition.broadcast()
        condition.unlock()
        if !wasClosed {
            continuation.yield(element)
        }
        continuation.finish()
    }

    func didConsumeOne() {
        condition.lock()
        if inFlight > 0 {
            inFlight -= 1
        }
        if inFlight < capacity {
            condition.signal()
        }
        condition.unlock()
    }

    func close() {
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
        continuation.finish()
    }
}

/// Bounded, delta-coalescing FIFO buffer backing an `AsyncStream<AgentEvent>`.
/// Consecutive streaming text/thinking deltas with the same `messageKey` coalesce in-place
/// while the consumer is busy, and control/terminal events (`.turnPhase`, `.nativeSessionID`,
/// `.ask`, `.askResolved`, `.exited`, `.rateLimitReset`) are never dropped.
final class CoalescingAgentEventBuffer: @unchecked Sendable {
    private static let softMaxBufferedEvents = 4096

    private let lock = NSLock()
    private var queue: [AgentEvent?] = []
    private var head = 0
    private var finished = false
    private var waiter: CheckedContinuation<AgentEvent?, Never>?

    lazy var stream: AsyncStream<AgentEvent> = AsyncStream { [weak self] in
        guard let self else { return nil }
        return await self.next()
    }

    func yield(_ event: AgentEvent) {
        let resumeWaiter: CheckedContinuation<AgentEvent?, Never>? = lock.withLock {
            guard !finished else { return nil }
            if let waiter {
                self.waiter = nil
                return waiter
            }

            if head < queue.count, let tail = queue[queue.count - 1] {
                if let merged = Self.coalesce(tail, with: event) {
                    queue[queue.count - 1] = merged
                    return nil
                }
            }

            if (queue.count - head) >= Self.softMaxBufferedEvents {
                dropDisposableEventLocked()
            }
            queue.append(event)
            return nil
        }
        resumeWaiter?.resume(returning: event)
    }

    func finish() {
        let resumeWaiter: CheckedContinuation<AgentEvent?, Never>? = lock.withLock {
            finished = true
            let w = waiter
            waiter = nil
            return w
        }
        resumeWaiter?.resume(returning: nil)
    }

    private func next() async -> AgentEvent? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<AgentEvent?, Never>) in
                let immediate: (hasValue: Bool, value: AgentEvent?) = lock.withLock {
                    if head < queue.count {
                        let ev = queue[head]
                        queue[head] = nil
                        head += 1
                        if head == queue.count {
                            queue.removeAll(keepingCapacity: queue.capacity <= 256)
                            head = 0
                        } else if head >= 256 && head * 2 >= queue.count {
                            queue.removeFirst(head)
                            head = 0
                        }
                        return (true, ev)
                    }
                    if finished || Task.isCancelled {
                        return (true, nil)
                    }
                    waiter = continuation
                    return (false, nil)
                }
                if immediate.hasValue {
                    continuation.resume(returning: immediate.value)
                }
            }
        } onCancel: {
            let cancelledWaiter: CheckedContinuation<AgentEvent?, Never>? = self.lock.withLock {
                let w = self.waiter
                self.waiter = nil
                return w
            }
            cancelledWaiter?.resume(returning: nil)
        }
    }

    private func dropDisposableEventLocked() {
        for idx in head..<queue.count {
            guard let ev = queue[idx] else { continue }
            switch ev {
            case .alive, .log:
                queue.remove(at: idx)
                return
            default:
                continue
            }
        }
    }

    private static func coalesce(_ previous: AgentEvent, with incoming: AgentEvent) -> AgentEvent? {
        switch (previous, incoming) {
        case (.aiText(let lhs, true, let lhsKey), .aiText(let rhs, true, let rhsKey)) where lhsKey == rhsKey:
            return .aiText(lhs + rhs, append: true, messageKey: lhsKey)
        case (.thinking(let lhs, true, let lhsKey), .thinking(let rhs, true, let rhsKey)) where lhsKey == rhsKey:
            return .thinking(lhs + rhs, append: true, messageKey: lhsKey)
        case (.alive, .alive):
            return .alive
        default:
            return nil
        }
    }
}

/// Linear-time O(N) newline-delimited byte splitter with bounded line size and clean
/// oversized-line recovery (drops remaining bytes up to the next `0x0A` without emitting
/// truncated fragments).
struct LineBufferSplitter: Sendable {
    let maxLineBytes: Int
    private var buffer: [UInt8] = []
    private var readOffset = 0
    private var scanOffset = 0
    private var discardingOversizedLine = false
    private var discardedBytes = 0

    init(maxLineBytes: Int) {
        self.maxLineBytes = max(1, maxLineBytes)
    }

    mutating func feed(
        _ bytes: UnsafeBufferPointer<UInt8>,
        onLine: (Data) -> Void,
        onOversizedDropped: (Int) -> Void
    ) {
        guard let base = bytes.baseAddress, bytes.count > 0 else { return }
        var pos = 0
        let total = bytes.count

        while pos < total {
            let remaining = total - pos
            let nlPtr = memchr(base.advanced(by: pos), 0x0A, remaining)
            let nlIndex: Int? = nlPtr.map { Int(bitPattern: $0) - Int(bitPattern: base) }

            if discardingOversizedLine {
                if let nl = nlIndex {
                    discardedBytes += (nl - pos)
                    let dropped = discardedBytes
                    discardingOversizedLine = false
                    discardedBytes = 0
                    onOversizedDropped(dropped)
                    pos = nl + 1
                } else {
                    discardedBytes += remaining
                    pos = total
                }
                continue
            }

            if let nl = nlIndex {
                let segLen = nl - pos
                let pendingLen = buffer.count - readOffset
                if pendingLen + segLen > maxLineBytes {
                    let dropped = pendingLen + segLen
                    buffer.removeAll(keepingCapacity: false)
                    readOffset = 0
                    scanOffset = 0
                    onOversizedDropped(dropped)
                } else if pendingLen == 0 {
                    onLine(Data(bytes: base.advanced(by: pos), count: segLen))
                } else {
                    buffer.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: pos), count: segLen))
                    let lineData = Data(buffer[readOffset..<buffer.count])
                    buffer.removeAll(keepingCapacity: buffer.capacity <= 65_536)
                    readOffset = 0
                    scanOffset = 0
                    onLine(lineData)
                }
                pos = nl + 1
            } else {
                let pendingLen = buffer.count - readOffset
                if pendingLen + remaining > maxLineBytes {
                    discardedBytes = pendingLen + remaining
                    discardingOversizedLine = true
                    buffer.removeAll(keepingCapacity: false)
                    readOffset = 0
                    scanOffset = 0
                } else {
                    if readOffset > 0 && readOffset >= buffer.count / 2 {
                        buffer.removeFirst(readOffset)
                        readOffset = 0
                    }
                    buffer.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: pos), count: remaining))
                    scanOffset = buffer.count
                }
                pos = total
            }
        }
    }

    mutating func finish(
        onLine: (Data) -> Void,
        onOversizedDropped: (Int) -> Void
    ) {
        if discardingOversizedLine {
            let dropped = discardedBytes
            discardingOversizedLine = false
            discardedBytes = 0
            onOversizedDropped(dropped)
            return
        }
        if readOffset < buffer.count {
            let lineData = Data(buffer[readOffset..<buffer.count])
            buffer.removeAll(keepingCapacity: false)
            readOffset = 0
            scanOffset = 0
            onLine(lineData)
        }
    }
}

struct ProcessExitInfo: Sendable {
    let exitCode: Int32?
    let signal: Int32?
    let spawnError: String?
    let stderrTail: String

    var summaryLine: String {
        let base: String
        if let spawnError {
            base = spawnError
        } else if let signal {
            base = "signal \(signal)"
        } else if let exitCode {
            base = "exit code \(exitCode)"
        } else {
            base = "exited"
        }
        let tail = stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
        if tail.isEmpty { return base }
        let lastLines = tail.split(whereSeparator: \.isNewline).suffix(5).joined(separator: " | ")
        return "\(base): \(String(lastLines.suffix(600)))"
    }
}

enum PosixProcessError: Error, LocalizedError, Sendable {
    case pipeFailed(Int32)
    case spawnFailed(String, Int32)
    case processNotRunning

    var errorDescription: String? {
        switch self {
        case .pipeFailed(let code):
            return "Failed to create IPC pipe: \(String(cString: strerror(code)))"
        case .spawnFailed(let binary, let code):
            return "Failed to launch \(binary): \(String(cString: strerror(code)))"
        case .processNotRunning:
            return "Agent process is no longer running"
        }
    }
}

/// Manages a single CLI subprocess speaking newline-delimited JSON over stdio.
final class PosixLineProcess: @unchecked Sendable {
    static let maxLineBytes = 32 * 1024 * 1024
    private static let maxStderrBytes = 4096

    /// Dedicated locked IO & lifecycle state captured STRONGLY by `closeStdin()`,
    /// `terminate()`'s 3-second SIGKILL escalator, `writeRaw(_:)`, and `waitpid`
    /// so releasing `PosixLineProcess` right after `terminate()` still closes stdin,
    /// still escalates to `SIGKILL` for SIGTERM-ignoring children, and still cancels
    /// the pending hard-kill under lock upon reap to guard against PID reuse.
    private final class ProcessIOState: @unchecked Sendable {
        let pid: Int32
        let stdinFD: Int32
        let writeQueue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.stdin")
        private let lock = NSLock()
        private let maxStderrBytes: Int
        private var stdinClosed = false
        private var exited = false
        private var stderrBuffer = ""
        private var hardKillWorkItem: DispatchWorkItem?

        init(pid: Int32, stdinFD: Int32, maxStderrBytes: Int) {
            self.pid = pid
            self.stdinFD = stdinFD
            self.maxStderrBytes = maxStderrBytes
        }

        var isAlive: Bool {
            lock.withLock { !exited }
        }

        func writeRaw(_ data: Data) {
            writeQueue.async { [self] in
                let fd = self.lock.withLock { self.stdinClosed || self.exited ? Int32(-1) : self.stdinFD }
                guard fd >= 0 else { return }
                data.withUnsafeBytes { rawBuffer in
                    guard let base = rawBuffer.baseAddress else { return }
                    var offset = 0
                    while offset < rawBuffer.count {
                        let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                        if written > 0 {
                            offset += written
                        } else if written < 0 && errno == EINTR {
                            continue
                        } else {
                            break
                        }
                    }
                }
            }
        }

        func closeStdin() {
            writeQueue.async { [self] in
                let fdToClose: Int32 = self.lock.withLock {
                    if self.stdinClosed { return -1 }
                    self.stdinClosed = true
                    return self.stdinFD
                }
                if fdToClose >= 0 {
                    Darwin.close(fdToClose)
                }
            }
        }

        func terminate(graceSeconds: TimeInterval) {
            let shouldTerminate = lock.withLock { !exited }
            guard shouldTerminate else { return }

            closeStdin()
            _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGTERM)

            let hardKill = DispatchWorkItem { [self] in
                let shouldKill = self.lock.withLock { () -> Bool in
                    if self.exited { return false }
                    self.hardKillWorkItem = nil
                    return true
                }
                guard shouldKill else { return }
                _ = AgentPidRegistry.killProcessGroup(self.pid, signal: SIGKILL)
            }
            let scheduled = lock.withLock { () -> Bool in
                if exited { return false }
                hardKillWorkItem?.cancel()
                hardKillWorkItem = hardKill
                return true
            }
            guard scheduled else { return }
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + max(0.05, graceSeconds),
                execute: hardKill
            )
        }

        /// Called immediately after `waitpid` reaps `pid` so a pending `SIGKILL` timer
        /// can never fire against a reused PID.
        func markExitedAndCancelHardKill() -> Bool {
            lock.withLock {
                if exited { return false }
                exited = true
                hardKillWorkItem?.cancel()
                hardKillWorkItem = nil
                return true
            }
        }

        func appendStderr(_ piece: String) {
            lock.withLock {
                stderrBuffer += piece
                if stderrBuffer.count > maxStderrBytes {
                    stderrBuffer = String(stderrBuffer.suffix(maxStderrBytes))
                }
            }
        }

        func snapshotStderr() -> String {
            lock.withLock { stderrBuffer }
        }
    }

    let pid: Int32
    let command: String

    private let registry: AgentPidRegistry
    private let ioState: ProcessIOState
    private let lineByteLimit: Int

    private let onJSON: @Sendable (JSONValue) -> Void
    private let onNonJSON: @Sendable (String) -> Void
    private let onExit: @Sendable (ProcessExitInfo) -> Void

    init(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String],
        registry: AgentPidRegistry = .shared,
        maxLineBytes: Int = PosixLineProcess.maxLineBytes,
        onJSON: @escaping @Sendable (JSONValue) -> Void,
        onNonJSON: @escaping @Sendable (String) -> Void = { _ in },
        onExit: @escaping @Sendable (ProcessExitInfo) -> Void = { _ in }
    ) throws {
        self.command = executablePath
        self.registry = registry
        self.lineByteLimit = max(1, maxLineBytes)
        self.onJSON = onJSON
        self.onNonJSON = onNonJSON
        self.onExit = onExit

        var inPipe: [Int32] = [-1, -1]
        var outPipe: [Int32] = [-1, -1]
        var errPipe: [Int32] = [-1, -1]

        func closeAllPipes() {
            for fd in inPipe + outPipe + errPipe where fd >= 0 {
                Darwin.close(fd)
            }
        }

        guard Darwin.pipe(&inPipe) == 0,
              Darwin.pipe(&outPipe) == 0,
              Darwin.pipe(&errPipe) == 0 else {
            let err = errno
            closeAllPipes()
            throw PosixProcessError.pipeFailed(err)
        }

        for fd in [inPipe[1], outPipe[0], errPipe[0]] {
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        // Prevent SIGPIPE from terminating Margin if a CLI subprocess exits before Darwin.write completes.
        _ = fcntl(inPipe[1], F_SETNOSIGPIPE, 1)

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }

        posix_spawn_file_actions_adddup2(&fileActions, inPipe[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, outPipe[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&fileActions, errPipe[1], STDERR_FILENO)
        posix_spawn_file_actions_addclose(&fileActions, inPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, inPipe[1])
        posix_spawn_file_actions_addclose(&fileActions, outPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, outPipe[1])
        posix_spawn_file_actions_addclose(&fileActions, errPipe[0])
        posix_spawn_file_actions_addclose(&fileActions, errPipe[1])

        // Set working directory safely in the spawned child (macOS 10.15+).
        _ = workingDirectory.withCString { cdir in
            posix_spawn_file_actions_addchdir_np(&fileActions, cdir)
        }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }

        // Place child in its own process group (pgid = pid) so kill(-pid, ...)
        // tears down the CLI and every subprocess it spawns.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)

        let argvStrings = [executablePath] + arguments
        let envStrings = environment.map { "\($0.key)=\($0.value)" }
        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnv = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgv { free(ptr) }
            for ptr in cEnv { free(ptr) }
        }

        var spawnedPid: pid_t = 0
        let spawnStatus = posix_spawn(&spawnedPid, executablePath, &fileActions, &attr, cArgv, cEnv)

        // Close child ends in parent regardless of spawn outcome.
        Darwin.close(inPipe[0])
        Darwin.close(outPipe[1])
        Darwin.close(errPipe[1])

        guard spawnStatus == 0 else {
            Darwin.close(inPipe[1])
            Darwin.close(outPipe[0])
            Darwin.close(errPipe[0])
            throw PosixProcessError.spawnFailed(executablePath, spawnStatus)
        }

        self.pid = spawnedPid
        self.ioState = ProcessIOState(pid: spawnedPid, stdinFD: inPipe[1], maxStderrBytes: Self.maxStderrBytes)
        registry.register(pid: spawnedPid, command: executablePath)

        startMonitoring(stdoutFD: outPipe[0], stderrFD: errPipe[0])
    }

    deinit {
        ioState.closeStdin()
    }

    var isAlive: Bool {
        ioState.isAlive
    }

    func writeJSON(_ value: JSONValue) throws {
        guard isAlive else { throw PosixProcessError.processNotRunning }
        let encoder = JSONEncoder()
        var data = try encoder.encode(value)
        data.append(0x0A) // '\n'
        writeRaw(data)
    }

    func writeRaw(_ data: Data) {
        ioState.writeRaw(data)
    }

    /// Graceful termination: close stdin, send SIGTERM to the entire process group,
    /// and escalate to SIGKILL after 3 seconds if still running.
    func terminate(graceSeconds: TimeInterval = 3.0) {
        ioState.terminate(graceSeconds: graceSeconds)
    }

    private func startMonitoring(stdoutFD: Int32, stderrFD: Int32) {
        let drainGroup = DispatchGroup()
        let maxLineBytes = self.lineByteLimit
        let ioState = self.ioState

        // Continuously drain stdout line-by-line on a dedicated background thread using O(N) scanning.
        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                Darwin.close(stdoutFD)
                drainGroup.leave()
            }
            var splitter = LineBufferSplitter(maxLineBytes: maxLineBytes)
            var chunk = [UInt8](repeating: 0, count: 16_384)
            while true {
                let count = Darwin.read(stdoutFD, &chunk, chunk.count)
                if count > 0 {
                    chunk.withUnsafeBufferPointer { fullBuf in
                        let slice = UnsafeBufferPointer(start: fullBuf.baseAddress, count: count)
                        splitter.feed(
                            slice,
                            onLine: { lineData in
                                self?.deliverLine(lineData)
                            },
                            onOversizedDropped: { dropped in
                                self?.onNonJSON("(dropped oversized stdout line: \(dropped) bytes)")
                            }
                        )
                    }
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            splitter.finish(
                onLine: { lineData in
                    self?.deliverLine(lineData)
                },
                onOversizedDropped: { dropped in
                    self?.onNonJSON("(dropped oversized stdout line: \(dropped) bytes)")
                }
            )
        }

        // Continuously drain stderr so the child can never deadlock on a full stderr pipe.
        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer {
                Darwin.close(stderrFD)
                drainGroup.leave()
            }
            var chunk = [UInt8](repeating: 0, count: 8_192)
            while true {
                let count = Darwin.read(stderrFD, &chunk, chunk.count)
                if count > 0 {
                    let piece = String(decoding: chunk[0..<count], as: UTF8.self)
                    ioState.appendStderr(piece)
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }

        // Wait for process exit and pipe drains, then reap any lingering grandchildren in the group.
        // Capture pid/registry/ioState strongly so zombies are always reaped, hardKill is cancelled
        // under lock before PID reuse is possible, and stdinFD is always closed even if `self` deallocated.
        let trackedPid = self.pid
        let trackedRegistry = self.registry
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var status: Int32 = 0
            while waitpid(trackedPid, &status, 0) < 0 {
                if errno == EINTR { continue }
                break
            }
            let firstExit = ioState.markExitedAndCancelHardKill()
            // Group-only SIGKILL ensures no grandchildren survive in this process group without
            // falling back to kill(trackedPid, ...) on a potentially reused PID.
            _ = Darwin.kill(-trackedPid, SIGKILL)
            trackedRegistry.unregister(pid: trackedPid)
            ioState.closeStdin()

            guard firstExit, let self else { return }

            // Wait briefly for stdout/stderr readers to deliver trailing output before firing onExit.
            _ = drainGroup.wait(timeout: .now() + .seconds(2))

            let exitCode: Int32? = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : nil
            let signalCode: Int32? = (status & 0x7f) != 0 ? (status & 0x7f) : nil
            let info = ProcessExitInfo(
                exitCode: exitCode,
                signal: signalCode,
                spawnError: nil,
                stderrTail: ioState.snapshotStderr()
            )
            self.onExit(info)
        }
    }

    private func deliverLine(_ data: Data) {
        let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let lineData = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(JSONValue.self, from: lineData) {
            onJSON(decoded)
        } else {
            onNonJSON(trimmed)
        }
    }
}
