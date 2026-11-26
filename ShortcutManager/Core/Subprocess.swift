import Darwin
import Foundation
import os

/// Event-driven wrapper around `Foundation.Process` with structured timeout support
/// and zero `Thread.sleep` busy-waiting or `@unchecked Sendable` state.
enum Subprocess {
    static let maxOutputBytes = 1_048_576
    static let truncationMarker = "\n... [output truncated]"

    enum TerminationReason: Equatable, Sendable {
        case exited(Int32)
        case timedOut
        case cancelled
        case spawnFailed(String)
    }

    struct Result: Sendable, Equatable {
        let exitCode: Int32
        let output: String
        let reason: TerminationReason

        var timedOut: Bool { reason == .timedOut }
        var succeeded: Bool { reason == .exited(0) }
    }

    private struct State: Sendable {
        var isCancelled = false
        var didTimeout = false
        var hasTerminated = false
        var didSendTerminate = false
        var pid: pid_t = 0
        var didResumeExit = false
        var exitContinuation: CheckedContinuation<Int32, Never>?
        var timeoutTask: Task<Void, Never>?
        var reason: TerminationReason?
    }

    private final class PipeReader: Sendable {
        private struct OutputState: Sendable {
            var data = Data()
            var isTruncated = false
            var isFinished = false
            var continuation: CheckedContinuation<(Data, Bool), Never>?
        }

        private enum ReadOutcome {
            case eofOrError
            case wouldBlock
        }

        private let readFd: Int32
        private let queue: DispatchQueue
        private let source: any DispatchSourceRead
        private let state = OSAllocatedUnfairLock(initialState: OutputState())

        init(readHandle: FileHandle) {
            let fd = readHandle.fileDescriptor
            self.readFd = fd
            let fdFlags = fcntl(fd, F_GETFL)
            if fdFlags >= 0 {
                _ = fcntl(fd, F_SETFL, fdFlags | O_NONBLOCK)
            }
            let queue = DispatchQueue(label: "ShortcutManager.Subprocess.read", qos: .utility)
            self.queue = queue
            self.source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)

            source.setEventHandler { [weak self] in
                guard let self else { return }
                if readLoop(stopOnWouldBlock: true) == .eofOrError {
                    finish()
                }
            }
            source.setCancelHandler {
                try? readHandle.close()
            }
            source.resume()
        }

        private static func appendOutput(_ bytes: ArraySlice<UInt8>, to state: inout OutputState) {
            guard !state.isFinished, !bytes.isEmpty else { return }
            let remaining = Subprocess.maxOutputBytes - state.data.count
            if remaining > 0 {
                let count = min(remaining, bytes.count)
                state.data.append(contentsOf: bytes.prefix(count))
            }
            if bytes.count > remaining {
                state.isTruncated = true
            }
        }

        @discardableResult
        private func readLoop(stopOnWouldBlock: Bool) -> ReadOutcome {
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                let bytesRead = Darwin.read(readFd, &buffer, buffer.count)
                if bytesRead > 0 {
                    let slice = buffer[..<bytesRead]
                    state.withLock { s in
                        Self.appendOutput(slice, to: &s)
                    }
                } else if bytesRead == 0 {
                    return .eofOrError
                } else if errno == EINTR {
                    continue
                } else if stopOnWouldBlock && (errno == EAGAIN || errno == EWOULDBLOCK) {
                    return .wouldBlock
                } else {
                    return .eofOrError
                }
            }
        }

        private func finish() {
            let alreadyFinished = state.withLock { $0.isFinished }
            if !alreadyFinished {
                _ = readLoop(stopOnWouldBlock: false)
            }
            source.cancel()
            let (continuation, data, truncated) = state.withLock { s -> (CheckedContinuation<(Data, Bool), Never>?, Data, Bool) in
                guard !s.isFinished else { return (nil, Data(), false) }
                s.isFinished = true
                let cont = s.continuation
                s.continuation = nil
                return (cont, s.data, s.isTruncated)
            }
            continuation?.resume(returning: (data, truncated))
        }

        func cancel() {
            let continuation = state.withLock { s -> CheckedContinuation<(Data, Bool), Never>? in
                s.isFinished = true
                let cont = s.continuation
                s.continuation = nil
                return cont
            }
            source.cancel()
            continuation?.resume(returning: (Data(), false))
        }

        func drainAndAwaitOutput() async -> String {
            let (outputData, outputTruncated): (Data, Bool)
            if let ready = state.withLock({ s -> (Data, Bool)? in
                s.isFinished ? (s.data, s.isTruncated) : nil
            }) {
                (outputData, outputTruncated) = ready
            } else {
                // If an orphaned grandchild inherited the pipe write FD, bound the wait for EOF.
                let drainTask = Task.detached { [weak self] in
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled, let self else { return }
                    self.queue.async {
                        self.finish()
                    }
                }

                (outputData, outputTruncated) = await withCheckedContinuation { continuation in
                    let ready: (Data, Bool)? = state.withLock { s in
                        if s.isFinished {
                            return (s.data, s.isTruncated)
                        }
                        s.continuation = continuation
                        return nil
                    }
                    if let ready {
                        continuation.resume(returning: ready)
                    }
                }

                drainTask.cancel()
            }

            source.cancel()

            var output = String(decoding: outputData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if outputTruncated {
                output = output.isEmpty
                    ? Subprocess.truncationMarker.trimmingCharacters(in: .newlines)
                    : output + Subprocess.truncationMarker
            }
            return output
        }
    }

    private static func descendantPIDs(of rootPID: pid_t, limit: Int = 256) -> [pid_t] {
        guard rootPID > 0 else { return [] }
        var result: [pid_t] = []
        var visited: Set<pid_t> = [rootPID]
        var queue: [pid_t] = [rootPID]
        var index = 0

        while index < queue.count, result.count < limit {
            let parent = queue[index]
            index += 1
            let byteCount = proc_listchildpids(parent, nil, 0)
            guard byteCount > 0 else { continue }
            let count = Int(byteCount) / MemoryLayout<pid_t>.stride + 16
            var children = [pid_t](repeating: 0, count: count)
            let actualBytes = children.withUnsafeMutableBytes { buf in
                proc_listchildpids(parent, buf.baseAddress, Int32(buf.count))
            }
            guard actualBytes > 0 else { continue }
            let actualCount = min(children.count, Int(actualBytes) / MemoryLayout<pid_t>.stride)
            for child in children.prefix(actualCount) where child > 0 && !visited.contains(child) {
                visited.insert(child)
                result.append(child)
                queue.append(child)
                if result.count >= limit { break }
            }
        }
        return result
    }

    private static func signalProcessTree(pid: pid_t, signal: Int32) {
        guard pid > 0, pid != getpid() else { return }
        let pgid = getpgid(pid)
        if pgid == pid && pgid != getpgrp() {
            kill(-pgid, signal)
            return
        }
        let descendants = descendantPIDs(of: pid)
        kill(pid, signal)
        for child in descendants {
            kill(child, signal)
        }
    }

    private static func escalateTermination(pid: pid_t, state: OSAllocatedUnfairLock<State>) {
        signalProcessTree(pid: pid, signal: SIGTERM)
        Task.detached {
            try? await Task.sleep(for: .milliseconds(200))
            let pidToKill: pid_t? = state.withLock { s in
                guard !s.hasTerminated, s.pid == pid, s.pid > 0 else { return nil }
                return s.pid
            }
            if let pidToKill {
                signalProcessTree(pid: pidToKill, signal: SIGKILL)
            }
        }
    }

    private static func abortRun(
        process: Process,
        writePipe: FileHandle,
        pipeReader: PipeReader,
        state: OSAllocatedUnfairLock<State>,
        reason: TerminationReason
    ) {
        process.terminationHandler = nil
        try? writePipe.close()
        let exitCont = state.withLock { s -> CheckedContinuation<Int32, Never>? in
            if case .cancelled = reason {
                s.isCancelled = true
            }
            s.reason = reason
            s.hasTerminated = true
            let ec = s.didResumeExit ? nil : s.exitContinuation
            s.didResumeExit = true
            s.exitContinuation = nil
            return ec
        }
        pipeReader.cancel()
        exitCont?.resume(returning: -1)
    }

    enum EnvironmentMode: Equatable, Sendable {
        case scrubbed
        case minimal
    }

    private static let strippedEnvironmentKeys: Set<String> = [
        "ZDOTDIR", "BASH_ENV", "ENV", "IFS", "CDPATH", "FPATH",
        "SHELLOPTS", "BASHOPTS", "RUBYOPT", "PERL5OPT", "NODE_OPTIONS", "PROMPT_COMMAND"
    ]

    private static let strippedEnvironmentPrefixes: [String] = [
        "DYLD_", "LD_", "PYTHON"
    ]

    static func environment(
        for mode: EnvironmentMode,
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        switch mode {
        case .minimal:
            var env: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            for key in ["HOME", "USER", "TMPDIR", "LANG"] {
                if let value = base[key], !value.isEmpty {
                    env[key] = value
                }
            }
            return env

        case .scrubbed:
            return base.filter { key, _ in
                let upper = key.uppercased()
                if strippedEnvironmentKeys.contains(upper) {
                    return false
                }
                if strippedEnvironmentPrefixes.contains(where: { upper.hasPrefix($0) }) {
                    return false
                }
                return true
            }
        }
    }

    static func run(
        executable: String,
        arguments: [String] = [],
        timeout: Duration = .seconds(60),
        environmentMode: EnvironmentMode = .scrubbed
    ) async -> Result {
        if Task.isCancelled {
            return Result(exitCode: -1, output: "", reason: .cancelled)
        }

        let effectiveTimeout = max(timeout, .milliseconds(1))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment(for: environmentMode)

        let pipe = Pipe()
        _ = fcntl(pipe.fileHandleForReading.fileDescriptor, F_SETFD, FD_CLOEXEC)
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let state = OSAllocatedUnfairLock(initialState: State())
        let pipeReader = PipeReader(readHandle: pipe.fileHandleForReading)
        let writePipe = pipe.fileHandleForWriting

        return await withTaskCancellationHandler {
            let exitStatus: Int32 = await withCheckedContinuation { continuation in
                let cancelledBeforeSetup = state.withLock { s -> Bool in
                    s.exitContinuation = continuation
                    return s.isCancelled || Task.isCancelled
                }

                if cancelledBeforeSetup {
                    abortRun(
                        process: process,
                        writePipe: writePipe,
                        pipeReader: pipeReader,
                        state: state,
                        reason: .cancelled
                    )
                    return
                }

                process.terminationHandler = { terminated in
                    terminated.terminationHandler = nil
                    let (cont, timer) = state.withLock { s -> (CheckedContinuation<Int32, Never>?, Task<Void, Never>?) in
                        s.hasTerminated = true
                        if s.isCancelled {
                            s.reason = .cancelled
                        } else if s.didTimeout {
                            s.reason = .timedOut
                        } else {
                            s.reason = .exited(terminated.terminationStatus)
                        }
                        let c = s.didResumeExit ? nil : s.exitContinuation
                        s.didResumeExit = true
                        s.exitContinuation = nil
                        let t = s.timeoutTask
                        s.timeoutTask = nil
                        return (c, t)
                    }
                    timer?.cancel()
                    cont?.resume(returning: terminated.terminationStatus)
                }

                let cancelledBeforeRun = state.withLock { $0.isCancelled } || Task.isCancelled
                if cancelledBeforeRun {
                    abortRun(
                        process: process,
                        writePipe: writePipe,
                        pipeReader: pipeReader,
                        state: state,
                        reason: .cancelled
                    )
                    return
                }

                do {
                    try process.run()
                } catch {
                    abortRun(
                        process: process,
                        writePipe: writePipe,
                        pipeReader: pipeReader,
                        state: state,
                        reason: .spawnFailed(error.localizedDescription)
                    )
                    return
                }

                // Close parent's copy of the pipe write FD immediately so EOF triggers as soon as the child exits.
                try? writePipe.close()

                let spawnedPID = process.processIdentifier
                let shouldTerminateImmediately: pid_t? = state.withLock { s in
                    s.pid = spawnedPID
                    if (s.isCancelled || Task.isCancelled) && !s.hasTerminated && !s.didSendTerminate && spawnedPID > 0 {
                        s.isCancelled = true
                        s.didSendTerminate = true
                        return spawnedPID
                    }
                    return nil
                }

                if let pid = shouldTerminateImmediately {
                    Self.escalateTermination(pid: pid, state: state)
                    return
                }

                let timeoutTask = Task.detached {
                    try? await Task.sleep(for: effectiveTimeout)
                    guard !Task.isCancelled else { return }
                    let pidToTerminate: pid_t? = state.withLock { s in
                        guard !s.hasTerminated, !s.isCancelled, s.pid > 0 else { return nil }
                        s.didTimeout = true
                        guard !s.didSendTerminate else { return nil }
                        s.didSendTerminate = true
                        return s.pid
                    }
                    if let pid = pidToTerminate {
                        Self.escalateTermination(pid: pid, state: state)
                    }
                }

                let alreadyTerminatedOrCancelled = state.withLock { s -> Bool in
                    if s.hasTerminated || s.isCancelled { return true }
                    s.timeoutTask = timeoutTask
                    return false
                }
                if alreadyTerminatedOrCancelled {
                    timeoutTask.cancel()
                }
            }

            let output = await pipeReader.drainAndAwaitOutput()
            let reason = state.withLock { $0.reason } ?? .exited(exitStatus)
            return Result(exitCode: exitStatus, output: output, reason: reason)
        } onCancel: {
            let (timer, pidToTerminate) = state.withLock { s -> (Task<Void, Never>?, pid_t?) in
                s.isCancelled = true
                let t = s.timeoutTask
                s.timeoutTask = nil
                guard !s.hasTerminated, !s.didSendTerminate, s.pid > 0 else {
                    return (t, nil)
                }
                s.didSendTerminate = true
                return (t, s.pid)
            }
            timer?.cancel()
            if let pid = pidToTerminate {
                Self.escalateTermination(pid: pid, state: state)
            }
        }
    }
}
