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
    }

    static func run(
        executable: String,
        arguments: [String] = [],
        timeout: Duration = .seconds(60)
    ) async -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let state = OSAllocatedUnfairLock(initialState: State())

        // Read pipe output concurrently on a detached task so a chatty child process
        // can never block on a full OS pipe buffer.
        let readHandle = pipe.fileHandleForReading
        let outputTask = Task.detached(priority: .userInitiated) {
            let data = (try? readHandle.readToEnd()) ?? Data()
            return String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let exitStatus: Int32 = await withCheckedContinuation { continuation in
            process.terminationHandler = { terminated in
                continuation.resume(returning: terminated.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                try? pipe.fileHandleForWriting.close()
                continuation.resume(returning: -1)
                return
            }

            Task.detached {
                try? await Task.sleep(for: timeout)
                guard process.isRunning else { return }
                state.withLock { $0.didTimeout = true }
                process.terminate()
            }
        }

        let output = await outputTask.value
        let timedOut = state.withLock { $0.didTimeout }
        return Result(exitCode: exitStatus, timedOut: timedOut, output: output)
    }
}
