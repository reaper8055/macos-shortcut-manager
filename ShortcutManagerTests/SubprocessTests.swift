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

    func testEnvironmentScrubbedAndMinimalModes() async {
        let dirtyBase: [String: String] = [
            "PATH": "/custom/bin:/usr/bin",
            "HOME": "/Users/tester",
            "USER": "tester",
            "TMPDIR": "/tmp",
            "LANG": "en_US.UTF-8",
            "SAFE_CUSTOM": "keep",
            "DYLD_INSERT_LIBRARIES": "/tmp/evil.dylib",
            "LD_PRELOAD": "/tmp/evil.so",
            "ZDOTDIR": "/tmp/zdot",
            "BASH_ENV": "/tmp/bashenv",
            "ENV": "/tmp/env",
            "IFS": ":",
            "CDPATH": "/tmp",
            "FPATH": "/tmp/fpath",
            "SHELLOPTS": "xtrace",
            "BASHOPTS": "extdebug",
            "PYTHONSTARTUP": "/tmp/py.py",
            "PYTHONPATH": "/tmp/py",
            "RUBYOPT": "-r/tmp/evil",
            "PERL5OPT": "-Mevil",
            "NODE_OPTIONS": "--require=/tmp/evil.js",
            "PROMPT_COMMAND": "echo evil"
        ]

        let scrubbed = Subprocess.environment(for: .scrubbed, base: dirtyBase)
        XCTAssertEqual(scrubbed["HOME"], "/Users/tester")
        XCTAssertEqual(scrubbed["SAFE_CUSTOM"], "keep")
        for strippedKey in [
            "DYLD_INSERT_LIBRARIES", "LD_PRELOAD", "ZDOTDIR", "BASH_ENV", "ENV",
            "IFS", "CDPATH", "FPATH", "SHELLOPTS", "BASHOPTS", "PYTHONSTARTUP",
            "PYTHONPATH", "RUBYOPT", "PERL5OPT", "NODE_OPTIONS", "PROMPT_COMMAND"
        ] {
            XCTAssertNil(scrubbed[strippedKey], "Expected \(strippedKey) to be stripped in .scrubbed mode")
        }

        let minimal = Subprocess.environment(for: .minimal, base: dirtyBase)
        XCTAssertEqual(minimal["PATH"], "/usr/bin:/bin:/usr/sbin:/sbin")
        XCTAssertEqual(minimal["HOME"], "/Users/tester")
        XCTAssertEqual(minimal["USER"], "tester")
        XCTAssertEqual(minimal["TMPDIR"], "/tmp")
        XCTAssertEqual(minimal["LANG"], "en_US.UTF-8")
        XCTAssertNil(minimal["SAFE_CUSTOM"])
        XCTAssertNil(minimal["DYLD_INSERT_LIBRARIES"])

        let envOutput = await Subprocess.run(executable: "/usr/bin/env", environmentMode: .minimal)
        XCTAssertTrue(envOutput.succeeded)
        let lines = envOutput.output.split(separator: "\n").map(String.init)
        XCTAssertTrue(lines.contains("PATH=/usr/bin:/bin:/usr/sbin:/sbin"))
        XCTAssertTrue(lines.allSatisfy { line in
            ["PATH=", "HOME=", "USER=", "TMPDIR=", "LANG="].contains { line.hasPrefix($0) }
        })
    }

    func testNonPositiveTimeoutIsClampedToMinimumAndTimesOut() async {
        let result = await Subprocess.run(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: .zero
        )
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.timedOut)
    }
}
