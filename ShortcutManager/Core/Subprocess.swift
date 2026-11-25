import Darwin
import Foundation
import os

/// Event-driven wrapper around `Foundation.Process` with structured timeout support
/// and zero `Thread.sleep` busy-waiting or `@unchecked Sendable` state.
enum Subprocess {
    struct Result: Sendable, Equatable {
        let exitCode: Int32
        let timedOut: Bool
        let output: String

        var succeeded: Bool { !timedOut && exitCode == 0 }
    }

    private struct State: Sendable {
        var didTimeout = false
        var hasTerminated = false
        var didResumeExit = false
        var exitContinuation: CheckedContinuation<Int32, Never>?
        var timeoutTask: Task<Void, Never>?
        var outputData = Data()
        var didFinishOutput = false
        var outputContinuation: CheckedContinuation<Data, Never>?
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

        let finishOutput: @Sendable (DispatchSourceRead) -> Void = { source in
            source.cancel()
            let (cont, data) = state.withLock { s -> (CheckedContinuation<Data, Never>?, Data) in
                guard !s.didFinishOutput else { return (nil, Data()) }
                s.didFinishOutput = true
                let c = s.outputContinuation
                s.outputContinuation = nil
                return (c, s.outputData)
            }
            cont?.resume(returning: data)
        }

        let readSource = DispatchSource.makeReadSource(
            fileDescriptor: readFd,
            queue: DispatchQueue.global(qos: .utility)
        )
        readSource.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 16384)
            while true {
                let bytesRead = Darwin.read(readFd, &buffer, buffer.count)
                if bytesRead > 0 {
                    let chunk = Data(buffer[..<bytesRead])
                    state.withLock { s in
                        if !s.didFinishOutput {
                            s.outputData.append(chunk)
                        }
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
                state.withLock { $0.exitContinuation = continuation }

                if Task.isCancelled {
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

                let timeoutTask = Task.detached {
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    let shouldTerminate = state.withLock { !$0.hasTerminated } && process.isRunning
                    guard shouldTerminate else { return }
                    state.withLock { $0.didTimeout = true }
                    process.terminate()
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled else { return }
                    let stillRunning = state.withLock { !$0.hasTerminated } && process.isRunning
                    let pid = process.processIdentifier
                    if stillRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }

                let alreadyTerminated = state.withLock { s -> Bool in
                    if s.hasTerminated { return true }
                    s.timeoutTask = timeoutTask
                    return false
                }
                if alreadyTerminated {
                    timeoutTask.cancel()
                }
            }

            // If an orphaned grandchild inherited the pipe write FD, bound the wait for EOF.
            let drainTask = Task.detached {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                finishOutput(readSource)
            }

            let outputData: Data = await withCheckedContinuation { continuation in
                let ready: Data? = state.withLock { s in
                    if s.didFinishOutput {
                        return s.outputData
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

            let output = String(decoding: outputData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let timedOut = state.withLock { $0.didTimeout }
            return Result(exitCode: exitStatus, timedOut: timedOut, output: output)
        } onCancel: {
            let timer = state.withLock { s -> Task<Void, Never>? in
                let t = s.timeoutTask
                s.timeoutTask = nil
                return t
            }
            timer?.cancel()
            if state.withLock({ !$0.hasTerminated }) && process.isRunning {
                process.terminate()
                Task.detached {
                    try? await Task.sleep(for: .milliseconds(200))
                    let stillRunning = state.withLock { !$0.hasTerminated } && process.isRunning
                    let pid = process.processIdentifier
                    if stillRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
        }
    }
}
