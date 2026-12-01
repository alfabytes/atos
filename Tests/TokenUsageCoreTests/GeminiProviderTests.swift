import Foundation
import SQLite3
import Testing
@testable import TokenUsageCore

private struct MockGeminiRunner: ProcessRunner {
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

private func makeTempT3Database(now: Date) throws -> String {
    let path = "/tmp/token-usage-t3-test-\(UUID().uuidString).sqlite"
    var db: OpaquePointer?
    guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
        throw NSError(domain: "TestSQLite", code: 1)
    }
    defer { sqlite3_close(db) }

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let todayStr = iso.string(from: now)
    let twoDaysAgoStr = iso.string(from: now.addingTimeInterval(-2 * 86400))

    let statements = [
        """
        CREATE TABLE orchestration_v2_projection_provider_threads (
            provider_thread_id TEXT PRIMARY KEY,
            provider TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE orchestration_v2_projection_runs (
            run_id TEXT PRIMARY KEY,
            provider_thread_id TEXT,
            payload_json TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE orchestration_v2_projection_provider_turns (
            provider_turn_id TEXT PRIMARY KEY,
            provider_thread_id TEXT NOT NULL,
            status TEXT NOT NULL,
            completed_at TEXT,
            payload_json TEXT NOT NULL
        );
        """,
        "INSERT INTO orchestration_v2_projection_provider_threads VALUES ('pt1', 'antigravity');",
        "INSERT INTO orchestration_v2_projection_provider_threads VALUES ('pt2', 'antigravity_2');",
        "INSERT INTO orchestration_v2_projection_provider_threads VALUES ('pt3', 'codex');",
        "INSERT INTO orchestration_v2_projection_runs VALUES ('r1', 'pt1', '{\"modelSelection\":{\"model\":\"gemini-4-neon\"}}');",
        "INSERT INTO orchestration_v2_projection_runs VALUES ('r2', 'pt2', '{\"modelSelection\":{\"model\":\"gemini-4-hydrogen\"}}');",
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't1', 'pt1', 'completed', '\(todayStr)',
            '{"turnTokenUsage":{"inputTokens":1000,"cachedInputTokens":800,"outputTokens":200,"reasoningTokens":50,"models":["gemini-4-neon"]}}'
        );
        """,
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't2', 'pt2', 'completed', '\(todayStr)',
            '{"turnTokenUsage":{"inputTokens":500,"cachedInputTokens":0,"outputTokens":100,"reasoningTokens":0}}'
        );
        """,
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't3', 'pt1', 'completed', '\(twoDaysAgoStr)',
            '{"turnTokenUsage":null}'
        );
        """,
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't4', 'pt3', 'completed', '\(twoDaysAgoStr)',
            '{"turnTokenUsage":{"inputTokens":9999,"outputTokens":111,"models":["gpt-6.2-sol"]}}'
        );
        """
    ]

    for sql in statements {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw NSError(domain: "TestSQLite", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }
    return path
}

@Test func geminiParserExtractsGeminiModelsGroupOnly() throws {
    let fixture = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.8275,"reset_time":"2026-12-08T10:18:19Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.4845,"reset_time":"2026-12-01T20:18:19Z"}
      ]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}
      ]}
    ]}}}
    """
    let windows = try GeminiUsageParser.parseQuotaWindows(from: Data(fixture.utf8))
    #expect(windows.count == 2)
    #expect(windows.first(where: { $0.kind == .weekly })?.remainingPercent == 83)
    #expect(windows.first(where: { $0.kind == .fiveHour })?.remainingPercent == 48)
}

@Test func geminiParserRejectsNonSuccessStatus() {
    let fixture = #"{"status":"ERROR","response":"Not authenticated"}"#
    #expect(throws: Error.self) {
        _ = try GeminiUsageParser.parseQuotaWindows(from: Data(fixture.utf8))
    }
}

@Test func t3SQLiteReaderAggregatesProfilesModelsAndNullFallbacks() throws {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let dbPath = try makeTempT3Database(now: now)
    defer { try? FileManager.default.removeItem(atPath: dbPath) }

    var utcCalendar = Calendar(identifier: .gregorian)
    utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!

    let reader = T3SQLiteReader(databasePath: dbPath)
    let summary = try reader.readAntigravityUsage(now: now, calendar: utcCalendar)

    #expect(summary.todayTokens == 1_800)
    #expect(summary.sevenDayTokens == 1_800)
    #expect(summary.dailySeries.count == 7)
    #expect(summary.byModel.first(where: { $0.modelName == "gemini-4-neon" })?.sevenDayTokens == 1_200)
    #expect(summary.byModel.first(where: { $0.modelName == "gemini-4-hydrogen" })?.sevenDayTokens == 600)
    #expect(summary.byProfile.first(where: { $0.profileName == "antigravity" })?.sevenDayTokens == 1_200)
    #expect(summary.byProfile.first(where: { $0.profileName == "antigravity_2" })?.sevenDayTokens == 600)
}

@Test func t3SQLiteReaderReturnsEmptyWhenDatabaseMissing() throws {
    let reader = T3SQLiteReader(databasePath: "/tmp/nonexistent-t3-state-\(UUID().uuidString).sqlite")
    let summary = try reader.readAntigravityUsage(now: Date())
    #expect(summary.todayTokens == 0)
    #expect(summary.sevenDayTokens == 0)
    #expect(summary.dailySeries.count == 7)
}

@Test func geminiProviderCombinesQuotaAndTokens() async throws {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let dbPath = try makeTempT3Database(now: now)
    defer { try? FileManager.default.removeItem(atPath: dbPath) }

    let fixture = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.83,"reset_time":"2026-12-08T10:18:19Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.48,"reset_time":"2026-12-01T20:18:19Z"}
      ]}
    ]}}}
    """
    let runner = MockGeminiRunner(result: .success(ProcessResult(exitCode: 0, stdout: Data(fixture.utf8), stderr: Data())))
    let provider = GeminiProvider(
        binaryPathProvider: { "/usr/local/bin/agy" },
        runner: runner,
        sqliteReader: T3SQLiteReader(databasePath: dbPath)
    )

    let snapshot = try await provider.fetch(now: now).get()
    #expect(snapshot.id == .gemini)
    #expect(snapshot.displayName == "Gemini Models")
    #expect(snapshot.windows.count == 2)
    #expect(snapshot.lowestRemainingPercent == 48)
    #expect(snapshot.tokens.sevenDayTokens == 1_800)
    #expect(snapshot.isStale == false)
}
