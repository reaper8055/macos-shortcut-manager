import Darwin
import Foundation
import os

/// Event-driven wrapper around `Foundation.Process` with structured timeout support
/// and zero `Thread.sleep` busy-waiting or `@unchecked Sendable` state.
enum Subprocess {
    static let maxOutputBytes = 1_048_576
    static let truncationMarker = "\n... [output truncated]"

    struct Result: Sendable, Equatable {
        let exitCode: Int32
        let timedOut: Bool
        let output: String

        var succeeded: Bool { !timedOut && exitCode == 0 }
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
        var outputData = Data()
        var outputTruncated = false
        var didFinishOutput = false
        var outputContinuation: CheckedContinuation<(Data, Bool), Never>?
    }

    private static func appendOutput(_ bytes: ArraySlice<UInt8>, to state: inout State) {
        guard !state.didFinishOutput, !bytes.isEmpty else { return }
        let remaining = maxOutputBytes - state.outputData.count
        if remaining > 0 {
            let count = min(remaining, bytes.count)
            state.outputData.append(contentsOf: bytes.prefix(count))
        }
        if bytes.count > remaining {
            state.outputTruncated = true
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

    static func run(
        executable: String,
        arguments: [String] = [],
        timeout: Duration = .seconds(60)
    ) async -> Result {
        if Task.isCancelled {
            return Result(exitCode: -1, timedOut: false, output: "")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let state = OSAllocatedUnfairLock(initialState: State())
        let readHandle = pipe.fileHandleForReading
        let readFd = readHandle.fileDescriptor
        let fdFlags = fcntl(readFd, F_GETFL)
        if fdFlags >= 0 {
            _ = fcntl(readFd, F_SETFL, fdFlags | O_NONBLOCK)
        }

        let readQueue = DispatchQueue(label: "ShortcutManager.Subprocess.read", qos: .utility)

        let finishOutput: @Sendable (DispatchSourceRead) -> Void = { source in
            let alreadyFinished = state.withLock { $0.didFinishOutput }
            if !alreadyFinished {
                var buffer = [UInt8](repeating: 0, count: 16384)
                while true {
                    let bytesRead = Darwin.read(readFd, &buffer, buffer.count)
                    if bytesRead > 0 {
                        let slice = buffer[..<bytesRead]
                        state.withLock { s in
                            Self.appendOutput(slice, to: &s)
                        }
                    } else if bytesRead == 0 {
                        break
                    } else if errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
            }
            source.cancel()
            let (cont, data, truncated) = state.withLock { s -> (CheckedContinuation<(Data, Bool), Never>?, Data, Bool) in
                guard !s.didFinishOutput else { return (nil, Data(), false) }
                s.didFinishOutput = true
                let c = s.outputContinuation
                s.outputContinuation = nil
                return (c, s.outputData, s.outputTruncated)
            }
            cont?.resume(returning: (data, truncated))
        }

        let readSource = DispatchSource.makeReadSource(
            fileDescriptor: readFd,
            queue: readQueue
        )
        readSource.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 16384)
            while true {
                let bytesRead = Darwin.read(readFd, &buffer, buffer.count)
                if bytesRead > 0 {
                    let slice = buffer[..<bytesRead]
                    state.withLock { s in
                        Self.appendOutput(slice, to: &s)
                    }
                } else if bytesRead == 0 {
                    finishOutput(readSource)
                    return
                } else if errno == EINTR {
                    continue
                } else if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                } else {
                    finishOutput(readSource)
                    return
                }
            }
        }
        readSource.setCancelHandler {
            try? readHandle.close()
        }
        readSource.resume()

        return await withTaskCancellationHandler {
            let exitStatus: Int32 = await withCheckedContinuation { continuation in
                let cancelledBeforeSetup = state.withLock { s -> Bool in
                    s.exitContinuation = continuation
                    return s.isCancelled || Task.isCancelled
                }

                if cancelledBeforeSetup {
                    process.terminationHandler = nil
                    try? pipe.fileHandleForWriting.close()
                    let exitCont = state.withLock { s -> CheckedContinuation<Int32, Never>? in
                        s.isCancelled = true
                        s.hasTerminated = true
                        s.didFinishOutput = true
                        let ec = s.didResumeExit ? nil : s.exitContinuation
                        s.didResumeExit = true
                        s.exitContinuation = nil
                        return ec
                    }
                    readSource.cancel()
                    exitCont?.resume(returning: -1)
                    return
                }

                process.terminationHandler = { terminated in
                    terminated.terminationHandler = nil
                    let (cont, timer) = state.withLock { s -> (CheckedContinuation<Int32, Never>?, Task<Void, Never>?) in
                        s.hasTerminated = true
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
                    process.terminationHandler = nil
                    try? pipe.fileHandleForWriting.close()
                    let exitCont = state.withLock { s -> CheckedContinuation<Int32, Never>? in
                        s.isCancelled = true
                        s.hasTerminated = true
                        s.didFinishOutput = true
                        let ec = s.didResumeExit ? nil : s.exitContinuation
                        s.didResumeExit = true
                        s.exitContinuation = nil
                        return ec
                    }
                    readSource.cancel()
                    exitCont?.resume(returning: -1)
                    return
                }

                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    try? pipe.fileHandleForWriting.close()
                    let exitCont = state.withLock { s -> CheckedContinuation<Int32, Never>? in
                        s.hasTerminated = true
                        s.didFinishOutput = true
                        let ec = s.didResumeExit ? nil : s.exitContinuation
                        s.didResumeExit = true
                        s.exitContinuation = nil
                        return ec
                    }
                    readSource.cancel()
                    exitCont?.resume(returning: -1)
                    return
                }

                // Close parent's copy of the pipe write FD immediately so EOF triggers as soon as the child exits.
                try? pipe.fileHandleForWriting.close()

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
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    let pidToTerminate: pid_t? = state.withLock { s in
                        guard !s.hasTerminated, !s.isCancelled, s.pid > 0 else { return nil }
                        s.didTimeout = true
                        guard !s.didSendTerminate else { return nil }
                        s.didSendTerminate = true
                        return s.pid
                    }
                    guard let pid = pidToTerminate else { return }
                    Self.signalProcessTree(pid: pid, signal: SIGTERM)
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                    let pidToKill: pid_t? = state.withLock { s in
                        guard !s.hasTerminated, s.pid == pid, s.pid > 0 else { return nil }
                        return s.pid
                    }
                    if let pidToKill {
                        Self.signalProcessTree(pid: pidToKill, signal: SIGKILL)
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

            // If an orphaned grandchild inherited the pipe write FD, bound the wait for EOF.
            let drainTask = Task.detached {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                readQueue.async {
                    finishOutput(readSource)
                }
            }

            let (outputData, outputTruncated): (Data, Bool) = await withCheckedContinuation { continuation in
                let ready: (Data, Bool)? = state.withLock { s in
                    if s.didFinishOutput {
                        return (s.outputData, s.outputTruncated)
                    }
                    s.outputContinuation = continuation
                    return nil
                }
                if let ready {
                    continuation.resume(returning: ready)
                }
            }

            drainTask.cancel()
            readSource.cancel()

            var output = String(decoding: outputData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if outputTruncated {
                output = output.isEmpty
                    ? truncationMarker.trimmingCharacters(in: .newlines)
                    : output + truncationMarker
            }
            let timedOut = state.withLock { $0.didTimeout }
            return Result(exitCode: exitStatus, timedOut: timedOut, output: output)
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
