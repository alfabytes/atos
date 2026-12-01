import Foundation
import Testing
@testable import TokenUsageCore

@Test func binaryResolverPrefersOverrideThenStandardDirsThenPath() {
    let existing: Set<String> = ["/custom/agy", "/opt/homebrew/bin/codex", "/extra/bin/tool"]
    let resolver = BinaryResolver(
        searchDirectories: ["/Users/test/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"],
        environmentPath: "/usr/bin:/extra/bin",
        fileExists: { existing.contains($0) }
    )
    #expect(resolver.resolve(binaryName: "agy", overridePath: "/custom/agy") == "/custom/agy")
    #expect(resolver.resolve(binaryName: "codex", overridePath: nil) == "/opt/homebrew/bin/codex")
    #expect(resolver.resolve(binaryName: "tool", overridePath: nil) == "/extra/bin/tool")
    #expect(resolver.resolve(binaryName: "missing", overridePath: "/nope") == nil)
}

@Test func subprocessRunnerCapturesStdoutAndStdin() async throws {
    let runner = SubprocessRunner()
    let result = try await runner.run(
        executablePath: "/bin/cat",
        arguments: [],
        stdinData: Data("hello\n".utf8),
        timeoutSeconds: 5,
        stopAfterReadingLineMatching: nil
    )
    #expect(result.exitCode == 0)
    #expect(String(data: result.stdout, encoding: .utf8) == "hello\n")
}

@Test func subprocessRunnerTerminatesOnTimeout() async {
    let runner = SubprocessRunner()
    do {
        _ = try await runner.run(
            executablePath: "/bin/sleep",
            arguments: ["10"],
            stdinData: nil,
            timeoutSeconds: 0.3,
            stopAfterReadingLineMatching: nil
        )
        Issue.record("Expected timeout error")
    } catch let error as ProcessRunnerError {
        #expect(error == .timedOut(seconds: 0.3))
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

@Test func subprocessRunnerStopsEarlyOnMatchingLineAndTerminatesProcess() async throws {
    let runner = SubprocessRunner()
    let result = try await runner.run(
        executablePath: "/bin/sh",
        arguments: ["-c", "echo '{\"id\":1}'; echo '{\"id\":2}'; sleep 10"],
        stdinData: nil,
        timeoutSeconds: 5,
        stopAfterReadingLineMatching: { $0.contains("\"id\":2") }
    )
    let text = String(data: result.stdout, encoding: .utf8) ?? ""
    #expect(text.contains("\"id\":2"))
}

@Test func subprocessRunnerHandlesPreCancelledTaskWithoutHanging() async {
    let runner = SubprocessRunner()
    let task = Task<ProcessResult, Error> {
        // Yield until cancelled, then call runner while already cancelled
        while !Task.isCancelled {
            await Task.yield()
        }
        return try await runner.run(
            executablePath: "/bin/echo",
            arguments: ["hi"],
            stdinData: nil,
            timeoutSeconds: 5,
            stopAfterReadingLineMatching: nil
        )
    }
    task.cancel()

    do {
        _ = try await task.value
        Issue.record("Expected CancellationError")
    } catch is CancellationError {
        // Expected
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

@Test func subprocessRunnerNeverTruncatesFastExitingOutput() async throws {
    let runner = SubprocessRunner()
    let payload = String(repeating: "A", count: 32_768)
    for _ in 0..<15 {
        let result = try await runner.run(
            executablePath: "/bin/echo",
            arguments: [payload],
            stdinData: nil,
            timeoutSeconds: 5,
            stopAfterReadingLineMatching: nil
        )
        #expect(result.exitCode == 0)
        #expect(result.stdout.count == payload.count + 1)
    }
}
