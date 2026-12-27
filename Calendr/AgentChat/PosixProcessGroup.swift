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
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-o", "command=", "-p", String(pid)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        let bufferLock = NSLock()
        var data = Data()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { readGroup.leave() }
            let handle = pipe.fileHandleForReading
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                bufferLock.withLock { data.append(chunk) }
            }
        }

        do {
            try process.run()
        } catch {
            try? pipe.fileHandleForWriting.close()
            try? pipe.fileHandleForReading.close()
            return nil
        }
        // Close parent's write end so reader sees EOF when child exits.
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        _ = readGroup.wait(timeout: .now() + .seconds(2))
        try? pipe.fileHandleForReading.close()
        let text = bufferLock.withLock {
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.isEmpty ? nil : text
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
    private static let maxLineBytes = 32 * 1024 * 1024
    private static let maxStderrBytes = 4096

    let pid: Int32
    let command: String

    private let registry: AgentPidRegistry
    private let stdinFD: Int32
    private let stateLock = NSLock()
    private let writeQueue = DispatchQueue(label: "io.github.ber-ners.Margin.agent.stdin")
    private var stdinClosed = false
    private var exited = false
    private var stderrBuffer = ""
    private var hardKillWorkItem: DispatchWorkItem?

    private let onJSON: @Sendable (JSONValue) -> Void
    private let onNonJSON: @Sendable (String) -> Void
    private let onExit: @Sendable (ProcessExitInfo) -> Void

    init(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        environment: [String: String],
        registry: AgentPidRegistry = .shared,
        onJSON: @escaping @Sendable (JSONValue) -> Void,
        onNonJSON: @escaping @Sendable (String) -> Void = { _ in },
        onExit: @escaping @Sendable (ProcessExitInfo) -> Void = { _ in }
    ) throws {
        self.command = executablePath
        self.registry = registry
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
        self.stdinFD = inPipe[1]
        registry.register(pid: spawnedPid, command: executablePath)

        startMonitoring(stdoutFD: outPipe[0], stderrFD: errPipe[0])
    }

    deinit {
        closeStdin()
    }

    var isAlive: Bool {
        stateLock.withLock { !exited }
    }

    func writeJSON(_ value: JSONValue) throws {
        guard isAlive else { throw PosixProcessError.processNotRunning }
        let encoder = JSONEncoder()
        var data = try encoder.encode(value)
        data.append(0x0A) // '\n'
        writeRaw(data)
    }

    func writeRaw(_ data: Data) {
        writeQueue.async { [weak self] in
            guard let self else { return }
            let fd = self.stateLock.withLock { self.stdinClosed || self.exited ? Int32(-1) : self.stdinFD }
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

    /// Graceful termination: close stdin, send SIGTERM to the entire process group,
    /// and escalate to SIGKILL after 3 seconds if still running.
    func terminate() {
        let shouldTerminate: Bool = stateLock.withLock {
            if exited { return false }
            return true
        }
        guard shouldTerminate else { return }

        closeStdin()
        _ = AgentPidRegistry.killProcessGroup(pid, signal: SIGTERM)

        let hardKill = DispatchWorkItem { [weak self] in
            guard let self, self.isAlive else { return }
            _ = AgentPidRegistry.killProcessGroup(self.pid, signal: SIGKILL)
        }
        stateLock.withLock {
            hardKillWorkItem?.cancel()
            hardKillWorkItem = hardKill
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .seconds(3), execute: hardKill)
    }

    private func closeStdin() {
        writeQueue.async { [weak self] in
            guard let self else { return }
            let fdToClose: Int32 = self.stateLock.withLock {
                if self.stdinClosed { return -1 }
                self.stdinClosed = true
                return self.stdinFD
            }
            if fdToClose >= 0 {
                Darwin.close(fdToClose)
            }
        }
    }

    private func startMonitoring(stdoutFD: Int32, stderrFD: Int32) {
        let drainGroup = DispatchGroup()

        // Continuously drain stdout line-by-line on a dedicated background thread.
        drainGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                Darwin.close(stdoutFD)
                drainGroup.leave()
            }
            var pending = Data()
            var chunk = [UInt8](repeating: 0, count: 16_384)
            while true {
                let count = Darwin.read(stdoutFD, &chunk, chunk.count)
                if count > 0 {
                    pending.append(contentsOf: chunk[0..<count])
                    while let nlIndex = pending.firstIndex(of: 0x0A) {
                        let lineData = pending.subdata(in: 0..<nlIndex)
                        pending.removeSubrange(0...nlIndex)
                        self?.deliverLine(lineData)
                    }
                    if pending.count > Self.maxLineBytes {
                        let dropped = pending.count
                        pending.removeAll(keepingCapacity: false)
                        self?.onNonJSON("(dropped oversized stdout line: \(dropped) bytes)")
                    }
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            if !pending.isEmpty {
                self?.deliverLine(pending)
            }
        }

        // Continuously drain stderr so the child can never deadlock on a full stderr pipe.
        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            defer {
                Darwin.close(stderrFD)
                drainGroup.leave()
            }
            var chunk = [UInt8](repeating: 0, count: 8_192)
            while true {
                let count = Darwin.read(stderrFD, &chunk, chunk.count)
                if count > 0 {
                    let piece = String(decoding: chunk[0..<count], as: UTF8.self)
                    self?.appendStderr(piece)
                } else if count < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }

        // Wait for process exit and pipe drains, then reap any lingering grandchildren in the group.
        // Capture pid/registry strongly so zombies are always reaped even if `self` is released early.
        let trackedPid = self.pid
        let trackedRegistry = self.registry
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var status: Int32 = 0
            while waitpid(trackedPid, &status, 0) < 0 {
                if errno == EINTR { continue }
                break
            }
            // Ensure no grandchildren survive in this process group.
            _ = AgentPidRegistry.killProcessGroup(trackedPid, signal: SIGKILL)
            trackedRegistry.unregister(pid: trackedPid)
            guard let self else { return }
            self.closeStdin()

            // Wait briefly for stdout/stderr readers to deliver trailing output before firing onExit.
            _ = drainGroup.wait(timeout: .now() + .seconds(2))

            let exitCode: Int32? = (status & 0x7f) == 0 ? ((status >> 8) & 0xff) : nil
            let signalCode: Int32? = (status & 0x7f) != 0 ? (status & 0x7f) : nil

            let info: ProcessExitInfo? = self.stateLock.withLock {
                if self.exited { return nil }
                self.exited = true
                self.hardKillWorkItem?.cancel()
                self.hardKillWorkItem = nil
                return ProcessExitInfo(
                    exitCode: exitCode,
                    signal: signalCode,
                    spawnError: nil,
                    stderrTail: self.stderrBuffer
                )
            }
            if let info {
                self.onExit(info)
            }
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

    private func appendStderr(_ piece: String) {
        stateLock.withLock {
            stderrBuffer += piece
            if stderrBuffer.count > Self.maxStderrBytes {
                stderrBuffer = String(stderrBuffer.suffix(Self.maxStderrBytes))
            }
        }
    }
}
