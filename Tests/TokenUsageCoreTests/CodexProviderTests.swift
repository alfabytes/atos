import Foundation
import Testing
@testable import TokenUsageCore

private struct MockCodexRunner: ProcessRunner {
    let result: Result<ProcessResult, Error>

    func run(
        executablePath: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        try result.get()
    }
}

private func makeTempCodexSessionsDir(now: Date) throws -> (root: URL, jsonlURL: URL) {
    let root = URL(fileURLWithPath: "/tmp/token-usage-codex-test-\(UUID().uuidString)")
    let dayDir = root.appendingPathComponent("2026/12/01")
    try FileManager.default.createDirectory(at: dayDir, withIntermediateDirectories: true)

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let t1 = iso.string(from: now.addingTimeInterval(-300))
    let t2 = iso.string(from: now.addingTimeInterval(-240))
    let t3 = iso.string(from: now.addingTimeInterval(-180))
    let t4 = iso.string(from: now.addingTimeInterval(-120))
    let t5 = iso.string(from: now.addingTimeInterval(-60))

    let lines = [
        #"{"timestamp":"\#(t1)","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}"#,
        #"{"timestamp":"\#(t1)","type":"event_msg","payload":{"type":"token_count","info":null}}"#,
        #"{"timestamp":"\#(t2)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":700,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":1100},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":700,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":1100}},"rate_limits":{"plan_type":"plus","primary":{"used_percent":3.0,"window_minutes":300,"resets_at":1796157894},"secondary":{"used_percent":9.0,"window_minutes":10080,"resets_at":1796627190}}}}"#,
        #"{"timestamp":"\#(t3)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1000,"cached_input_tokens":700,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":1100},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":700,"output_tokens":100,"reasoning_output_tokens":20,"total_tokens":1100}}}}"#,
        #"{"timestamp":"\#(t4)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1500,"cached_input_tokens":1100,"output_tokens":150,"reasoning_output_tokens":30,"total_tokens":1650},"last_token_usage":{"input_tokens":500,"cached_input_tokens":400,"output_tokens":50,"reasoning_output_tokens":10,"total_tokens":550}}}}"#,
        #"{"timestamp":"\#(t5)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":200,"cached_input_tokens":100,"output_tokens":50,"reasoning_output_tokens":5,"total_tokens":250},"last_token_usage":{"input_tokens":200,"cached_input_tokens":100,"output_tokens":50,"reasoning_output_tokens":5,"total_tokens":250}}}}"#,
        #"{"timestamp":"\#(t5)","type":"event_msg""#
    ]

    let jsonlURL = dayDir.appendingPathComponent("rollout-test.jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: jsonlURL, atomically: true, encoding: .utf8)

    // Sibling .jsonl.zst file that must be ignored
    let zstURL = dayDir.appendingPathComponent("rollout-old.jsonl.zst")
    try Data([0x28, 0xB5, 0x2F, 0xFD]).write(to: zstURL)

    return (root, jsonlURL)
}

@Test func codexParserHandlesInterleavedNotificationsAndWindowDurationMapping() throws {
    let stdout = """
    {"id":1,"result":{"userAgent":"token-usage/1.0"}}
    {"method":"remoteControl/status/changed","params":{"status":"disabled"}}
    {"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"usedPercent":10,"windowDurationMins":10080,"resetsAt":1796627190},"secondary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1796157894}}}}
    """
    let parsed = try CodexQuotaParser.parseAppServerStdout(Data(stdout.utf8))
    #expect(parsed.planLabel == "Plus")
    #expect(parsed.windows.first(where: { $0.kind == .weekly })?.remainingPercent == 90)
    #expect(parsed.windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 75)
}

@Test func codexScannerDeduplicatesTotalsHandlesResetNullInfoAndTruncatedLine() async throws {
    let now = Date()
    let (root, _) = try makeTempCodexSessionsDir(now: now)
    defer { try? FileManager.default.removeItem(at: root) }

    let scanner = CodexSessionScanner(sessionsRootPath: root.path)
    let output = await scanner.scan(now: now)

    #expect(output.summary.todayTokens == 1_900)
    #expect(output.summary.sevenDayTokens == 1_900)
    #expect(output.summary.byModel.first(where: { $0.modelName == "gpt-6.2-sol" })?.sevenDayTokens == 1_900)
    #expect(output.latestFallbackQuota?.planLabel == "Plus")
    #expect(output.latestFallbackQuota?.windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 97)
    #expect(output.latestFallbackQuota?.windows.first(where: { $0.kind == .weekly })?.remainingPercent == 91)
}

@Test func codexScannerUsesCacheWhenFileUnchangedAndInvalidatesOnModification() async throws {
    let now = Date()
    let (root, jsonlURL) = try makeTempCodexSessionsDir(now: now)
    defer { try? FileManager.default.removeItem(at: root) }

    let scanner = CodexSessionScanner(sessionsRootPath: root.path)
    let first = await scanner.scan(now: now)
    #expect(first.summary.todayTokens == 1_900)

    // Append a valid new turn line (increasing cumulative total from 250 -> 550, delta +300)
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let t6 = iso.string(from: now)
    let extra = "\n" + #"{"timestamp":"\#(t6)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":450,"cached_input_tokens":100,"output_tokens":100,"reasoning_output_tokens":10,"total_tokens":550},"last_token_usage":{"input_tokens":250,"cached_input_tokens":0,"output_tokens":50,"reasoning_output_tokens":5,"total_tokens":300}}}}"# + "\n"
    let handle = try FileHandle(forWritingTo: jsonlURL)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(extra.utf8))
    try handle.close()

    let second = await scanner.scan(now: now)
    #expect(second.summary.todayTokens == 2_200)
}

@Test func codexProviderFallsBackToCachedJSONLRateLimitsWhenAppServerTimesOut() async throws {
    let now = Date()
    let (root, _) = try makeTempCodexSessionsDir(now: now)
    defer { try? FileManager.default.removeItem(at: root) }

    let runner = MockCodexRunner(result: .failure(ProcessRunnerError.timedOut(seconds: 15)))
    let scanner = CodexSessionScanner(sessionsRootPath: root.path)
    let provider = CodexProvider(
        binaryPathProvider: { "/opt/homebrew/bin/codex" },
        runner: runner,
        scanner: scanner
    )

    let snapshot = try await provider.fetch(now: now).get()
    #expect(snapshot.id == .codex)
    #expect(snapshot.isStale == true)
    #expect(snapshot.planLabel == "Plus")
    #expect(snapshot.windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 97)
    #expect(snapshot.windows.first(where: { $0.kind == .weekly })?.remainingPercent == 91)
    #expect(snapshot.errorMessage != nil)
    #expect(snapshot.tokens.todayTokens == 1_900)
}

@Test func codexProviderIgnoresSubstringId20AndMatchesExactId2() async throws {
    let now = Date()
    let emptyDir = URL(fileURLWithPath: "/tmp/token-usage-codex-empty-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: emptyDir) }

    // Create a fake codex script that emits {"id":20} first, then the real {"id":2} rateLimits response, then sleeps
    let scriptURL = emptyDir.appendingPathComponent("fake-codex.sh")
    let script = """
    #!/bin/sh
    echo '{"id":1,"result":{}}'
    echo '{"id":20,"method":"noise","params":{"thread_id":2}}'
    echo '{"id":2,"result":{"rateLimits":{"planType":"plus","primary":{"usedPercent":15,"windowDurationMins":300,"resetsAt":1796157894},"secondary":{"usedPercent":5,"windowDurationMins":10080,"resetsAt":1796627190}}}}'
    sleep 10
    """
    try script.write(to: scriptURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

    let provider = CodexProvider(
        binaryPathProvider: { scriptURL.path },
        runner: SubprocessRunner(),
        scanner: CodexSessionScanner(sessionsRootPath: emptyDir.path)
    )

    let snapshot = try await provider.fetch(now: now).get()
    #expect(snapshot.isStale == false)
    #expect(snapshot.windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 85)
    #expect(snapshot.windows.first(where: { $0.kind == .weekly })?.remainingPercent == 95)
}

@Test func codexProviderSurfacesNonZeroExitStderrWhenNoFallbackExists() async throws {
    let now = Date()
    let emptyDir = URL(fileURLWithPath: "/tmp/token-usage-codex-err-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: emptyDir) }

    let runner = MockCodexRunner(
        result: .success(ProcessResult(exitCode: 1, stdout: Data(), stderr: Data("not logged in\n".utf8)))
    )
    let provider = CodexProvider(
        binaryPathProvider: { "/opt/homebrew/bin/codex" },
        runner: runner,
        scanner: CodexSessionScanner(sessionsRootPath: emptyDir.path)
    )

    let result = await provider.fetch(now: now)
    switch result {
    case .success:
        Issue.record("Expected failure on non-zero exit")
    case .failure(let error):
        #expect((error as? ProcessRunnerError) == .nonZeroExit(code: 1, stderr: "not logged in\n"))
    }
}
