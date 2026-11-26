import XCTest
@testable import ShortcutManager

final class SubprocessTests: XCTestCase {
    func testSuccessAndOutput() async {
        let result = await Subprocess.run(executable: "/bin/echo", arguments: ["hello", "world"])
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.output, "hello world")
        XCTAssertEqual(result.reason, .exited(0))
    }

    func testNonZeroExit() async {
        let result = await Subprocess.run(executable: "/usr/bin/false")
        XCTAssertFalse(result.succeeded)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.reason, .exited(result.exitCode))
    }

    func testMissingExecutableReturnsSpawnFailed() async {
        let missing = await Subprocess.run(executable: "/nonexistent/binary/path")
        XCTAssertFalse(missing.succeeded)
        XCTAssertEqual(missing.exitCode, -1)
    }

    func testLargeOutputExceedingPipeBufferDoesNotDeadlock() async {
        let large = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=200 2>/dev/null | tr '\\0' 'A'"]
        )
        XCTAssertTrue(large.succeeded)
        XCTAssertEqual(large.output.count, 200 * 1024)
    }

    func testTimeoutTerminatesProcess() async {
        let result = await Subprocess.run(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: .milliseconds(150)
        )
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.timedOut)
        XCTAssertEqual(result.reason, .timedOut)
    }

    func testTimeoutEscalatesToSigkillAndReturnsWithOrphanedGrandchild() async {
        let sigtermIgnoredStart = ContinuousClock.now
        let killed = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "trap '' TERM; sleep 20"],
            timeout: .milliseconds(150)
        )
        XCTAssertTrue(killed.timedOut)
        XCTAssertLessThan(ContinuousClock.now - sigtermIgnoredStart, .seconds(10))

        let orphanStart = ContinuousClock.now
        let orphan = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "echo ready; sleep 8 &"],
            timeout: .seconds(15)
        )
        XCTAssertTrue(orphan.succeeded)
        XCTAssertEqual(orphan.output, "ready")
        XCTAssertLessThan(ContinuousClock.now - orphanStart, .seconds(5))
    }

    func testCancellationTerminatesProcess() async {
        let start = ContinuousClock.now
        let task = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["20"], timeout: .seconds(30))
        }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let result = await task.value
        XCTAssertFalse(result.succeeded)
        XCTAssertFalse(result.timedOut)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testPreCancelledTaskReturnsImmediately() async {
        let task = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["20"], timeout: .seconds(30))
        }
        task.cancel()
        let start = ContinuousClock.now
        let result = await task.value
        XCTAssertFalse(result.succeeded)
        XCTAssertEqual(result.exitCode, -1)
        XCTAssertEqual(result.reason, .cancelled)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(5))
    }

    func testTerminationReasons() async {
        let missing = await Subprocess.run(executable: "/nonexistent/binary/path")
        XCTAssertFalse(missing.succeeded)
        XCTAssertEqual(missing.exitCode, -1)
        XCTAssertFalse(missing.timedOut)
        if case .spawnFailed(let message) = missing.reason {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected .spawnFailed, got \(missing.reason)")
        }

        let exited = await Subprocess.run(executable: "/bin/echo", arguments: ["ok"])
        XCTAssertEqual(exited.reason, .exited(0))

        let timedOut = await Subprocess.run(executable: "/bin/sleep", arguments: ["5"], timeout: .milliseconds(100))
        XCTAssertEqual(timedOut.reason, .timedOut)

        let cancelTask = Task {
            await Subprocess.run(executable: "/bin/sleep", arguments: ["5"], timeout: .seconds(10))
        }
        try? await Task.sleep(for: .milliseconds(80))
        cancelTask.cancel()
        let cancelled = await cancelTask.value
        XCTAssertEqual(cancelled.reason, .cancelled)
    }

    func testOutputTruncationAndFastExit() async {
        let fastStart = ContinuousClock.now
        let fast = await Subprocess.run(executable: "/bin/echo", arguments: ["fast"])
        XCTAssertTrue(fast.succeeded)
        XCTAssertEqual(fast.output, "fast")
        XCTAssertLessThan(ContinuousClock.now - fastStart, .seconds(5))

        let overLimit = await Subprocess.run(
            executable: "/bin/zsh",
            arguments: ["-c", "dd if=/dev/zero bs=1024 count=1200 2>/dev/null | tr '\\0' 'A'"]
        )
        XCTAssertTrue(overLimit.succeeded)
        XCTAssertTrue(overLimit.output.hasSuffix("[output truncated]"))
        XCTAssertLessThanOrEqual(overLimit.output.count, Subprocess.maxOutputBytes + Subprocess.truncationMarker.count)
    }
}
