import Foundation
import SQLite3
import Testing
@testable import TokenUsageCore

private final class CapturingMultiAccountRunner: ProcessRunner, @unchecked Sendable {
    struct Invocation: Sendable {
        let executablePath: String
        let arguments: [String]
        let environmentOverrides: [String: String?]
    }

    private let lock = NSLock()
    private var _invocations: [Invocation] = []
    let handler: @Sendable (String, [String], [String: String?]) -> Result<ProcessResult, Error>

    init(handler: @escaping @Sendable (String, [String], [String: String?]) -> Result<ProcessResult, Error>) {
        self.handler = handler
    }

    var invocations: [Invocation] {
        lock.lock()
        defer { lock.unlock() }
        return _invocations
    }

    func run(
        executablePath: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environmentOverrides: [:],
            stdinData: stdinData,
            timeoutSeconds: timeoutSeconds,
            stopAfterReadingLineMatching: stopAfterReadingLineMatching
        )
    }

    private func record(_ invocation: Invocation) {
        lock.lock()
        defer { lock.unlock() }
        _invocations.append(invocation)
    }

    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String?],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        record(
            Invocation(
                executablePath: executablePath,
                arguments: arguments,
                environmentOverrides: environmentOverrides
            )
        )
        return try handler(executablePath, arguments, environmentOverrides).get()
    }
}

private func makeMultiAccountT3Database(now: Date) throws -> String {
    let path = "/tmp/token-usage-multi-t3-\(UUID().uuidString).sqlite"
    var db: OpaquePointer?
    guard sqlite3_open(path, &db) == SQLITE_OK, let db else {
        throw NSError(domain: "TestSQLite", code: 1)
    }
    defer { sqlite3_close(db) }

    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let todayStr = iso.string(from: now)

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
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't1', 'pt1', 'completed', '\(todayStr)',
            '{"turnTokenUsage":{"inputTokens":1000,"cachedInputTokens":500,"outputTokens":200,"reasoningTokens":10,"models":["gemini-4-neon"]}}'
        );
        """,
        """
        INSERT INTO orchestration_v2_projection_provider_turns VALUES (
            't2', 'pt2', 'completed', '\(todayStr)',
            '{"turnTokenUsage":{"inputTokens":400,"cachedInputTokens":0,"outputTokens":100,"reasoningTokens":0,"models":["gemini-4-hydrogen"]}}'
        );
        """
    ]

    for sql in statements {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TestSQLite", code: 2)
        }
    }
    return path
}

@Test func t3AccountDiscoveryParsesEnabledAntigravityProfilesAndHashes() throws {
    let root = "/tmp/atos-discovery-\(UUID().uuidString)"
    let providersRoot = "\(root)/providers/antigravity"
    let settingsPath = "\(root)/settings.json"
    let fm = FileManager.default
    defer { try? fm.removeItem(atPath: root) }

    let h1 = T3AccountDiscovery.sha256Hex("antigravity")
    let h2 = T3AccountDiscovery.sha256Hex("antigravity_2")
    let hDisabled = T3AccountDiscovery.sha256Hex("antigravity_disabled")
    #expect(h1 == "ac0a3dfd6dddb20962cecff6ee5fe65e19d3923be20e52c5ab52ff877f7e4c32")

    try fm.createDirectory(atPath: "\(providersRoot)/\(h1)/antigravity-acp", withIntermediateDirectories: true)
    try fm.createDirectory(atPath: "\(providersRoot)/\(h2)/antigravity-acp", withIntermediateDirectories: true)
    try fm.createDirectory(atPath: "\(providersRoot)/\(hDisabled)/antigravity-acp", withIntermediateDirectories: true)

    let settingsJSON = """
    {
      "providerInstances": {
        "antigravity_2": { "driver": "antigravity", "displayName": "agy_plus", "enabled": true },
        "antigravity": { "driver": "antigravity", "displayName": "agy_ayb_pro", "enabled": true },
        "antigravity_disabled": { "driver": "antigravity", "displayName": "disabled_one", "enabled": false },
        "antigravity_missing_dir": { "driver": "antigravity", "displayName": "missing_dir", "enabled": true },
        "codex": { "driver": "codex", "enabled": true }
      }
    }
    """
    try settingsJSON.write(toFile: settingsPath, atomically: true, encoding: .utf8)

    let discovery = T3AccountDiscovery(settingsPath: settingsPath, providersRootPath: providersRoot)
    let accounts = discovery.discoverAntigravityAccounts()

    #expect(accounts.count == 2)
    #expect(accounts[0].id == "antigravity")
    #expect(accounts[0].displayName == "agy_ayb_pro")
    #expect(accounts[0].geminiDirName == h1)
    #expect(accounts[1].id == "antigravity_2")
    #expect(accounts[1].displayName == "agy_plus")
    #expect(accounts[1].geminiDirName == h2)
}

@Test func t3SQLiteReaderSplitsUsageByAccount() throws {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let dbPath = try makeMultiAccountT3Database(now: now)
    defer { try? FileManager.default.removeItem(atPath: dbPath) }

    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(secondsFromGMT: 0)!

    let reader = T3SQLiteReader(databasePath: dbPath)
    let split = try reader.readAntigravityUsageByAccount(now: now, calendar: utc)

    #expect(split.combined.sevenDayTokens == 1_700)
    #expect(split.byAccount["antigravity"]?.sevenDayTokens == 1_200)
    #expect(split.byAccount["antigravity"]?.byModel.first?.modelName == "gemini-4-neon")
    #expect(split.byAccount["antigravity_2"]?.sevenDayTokens == 500)
    #expect(split.byAccount["antigravity_2"]?.byModel.first?.modelName == "gemini-4-hydrogen")
}

@Test func geminiProviderFetchesMultipleAccountsAndIsolatesPerAccountErrors() async throws {
    let now = Date(timeIntervalSince1970: 1_796_144_800)
    let dbPath = try makeMultiAccountT3Database(now: now)
    defer { try? FileManager.default.removeItem(atPath: dbPath) }

    let h1 = T3AccountDiscovery.sha256Hex("antigravity")
    let h2 = T3AccountDiscovery.sha256Hex("antigravity_2")
    let h3 = T3AccountDiscovery.sha256Hex("antigravity_3")
    let root = "/tmp/mock-antigravity-root"
    let accounts = [
        GeminiAccountProfile(id: "antigravity", displayName: "agy_ayb_pro", geminiDirName: h1, providersRootPath: root),
        GeminiAccountProfile(id: "antigravity_2", displayName: "agy_plus", geminiDirName: h2, providersRootPath: root),
        GeminiAccountProfile(id: "antigravity_3", displayName: "agy_sascha_pro", geminiDirName: h3, providersRootPath: root)
    ]

    let proFixture = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.20,"reset_time":"2026-12-08T10:18:19Z"},
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.67,"reset_time":"2026-12-04T13:48:12Z"}
      ]}
    ]}}}
    """
    let plusFixture = """
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.0,"reset_time":"2026-12-08T06:11:29Z"}
      ]}
    ]}}}
    """
    let ineligibleStderr = """
    Error: Eligibility check failed: Your current account is not eligible for Antigravity. Verify your account to continue.

    Please verify your account in your browser:
    https://accounts.google.com/v3/signin/continue?plt=secret
    """

    let runner = CapturingMultiAccountRunner { _, args, env in
        #expect(env["HOME"] == root)
        #expect(env["AGY_ACP_FORCE_FILE_STORAGE"] == "1")
        #expect(env["GEMINI_HOME"] == .some(nil))
        #expect(env["ANTIGRAVITY_APP_DATA_DIR"] == .some(nil))
        #expect(args.contains("--app_data_dir=antigravity-acp"))
        #expect(args.contains("usage"))
        #expect(args.contains("--json"))

        if args.contains("--gemini_dir=\(h1)") {
            return .success(ProcessResult(exitCode: 0, stdout: Data(proFixture.utf8), stderr: Data()))
        } else if args.contains("--gemini_dir=\(h2)") {
            return .success(ProcessResult(exitCode: 0, stdout: Data(plusFixture.utf8), stderr: Data()))
        } else {
            return .success(ProcessResult(exitCode: 1, stdout: Data(), stderr: Data(ineligibleStderr.utf8)))
        }
    }

    let provider = GeminiProvider(
        binaryPathProvider: { "/usr/local/bin/agy" },
        runner: runner,
        sqliteReader: T3SQLiteReader(databasePath: dbPath),
        accountsProvider: { accounts }
    )

    let snapshot = try await provider.fetch(now: now).get()
    #expect(runner.invocations.count == 3)
    #expect(snapshot.accounts.count == 3)

    #expect(snapshot.accounts[0].displayName == "agy_ayb_pro")
    #expect(snapshot.accounts[0].windows.count == 2)
    #expect(snapshot.accounts[0].tokens.sevenDayTokens == 1_200)
    #expect(snapshot.accounts[0].errorMessage == nil)

    #expect(snapshot.accounts[1].displayName == "agy_plus")
    #expect(snapshot.accounts[1].windows.count == 1)
    #expect(snapshot.accounts[1].windows.first?.remainingPercent == 0)
    #expect(snapshot.accounts[1].tokens.sevenDayTokens == 500)
    #expect(snapshot.accounts[1].errorMessage == nil)

    #expect(snapshot.accounts[2].displayName == "agy_sascha_pro")
    #expect(snapshot.accounts[2].windows.isEmpty)
    #expect(snapshot.accounts[2].errorMessage == "Eligibility check failed: Your current account is not eligible for Antigravity. Verify your account to continue.")

    // Menu bar dual segments should include both working accounts and skip the errored one
    let segments = UsageFormatters.menuBarDualSegments(snapshot: snapshot)
    #expect(segments.count == 2)
    #expect(segments[0].fiveHourText == "67%")
    #expect(segments[0].weeklyText == "20%")
    #expect(segments[1].fiveHourText == "--")
    #expect(segments[1].weeklyText == "0%")

    // Accessibility label mentions both working accounts
    let a11y = UsageFormatters.menuBarAccessibilityLabel(snapshots: [.gemini: snapshot])
    #expect(a11y.contains("agy_ayb_pro"))
    #expect(a11y.contains("agy_plus"))
}

@Test func subprocessRunnerAppliesAndUnsetsEnvironmentOverrides() async throws {
    let runner = SubprocessRunner()
    let result = try await runner.run(
        executablePath: "/bin/sh",
        arguments: ["-c", "printf '%s|%s' \"$ATOS_TEST_VAR\" \"${ATOS_REMOVED_VAR:-unset}\""],
        environmentOverrides: [
            "ATOS_TEST_VAR": "custom-value",
            "ATOS_REMOVED_VAR": nil
        ],
        stdinData: nil,
        timeoutSeconds: 5,
        stopAfterReadingLineMatching: nil
    )
    #expect(result.exitCode == 0)
    #expect(String(data: result.stdout, encoding: .utf8) == "custom-value|unset")
}
