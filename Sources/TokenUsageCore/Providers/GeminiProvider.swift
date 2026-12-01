import Foundation

public enum GeminiProviderError: Error, Sendable, LocalizedError {
    case binaryNotFound

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "agy CLI not found (set agyBinaryPath override if installed elsewhere)"
        }
    }
}

public struct GeminiProvider: UsageProvider {
    public let id: ProviderID = .gemini

    private let binaryPathProvider: @Sendable () -> String?
    private let runner: any ProcessRunner
    private let sqliteReader: T3SQLiteReader

    public init(
        binaryPathProvider: @escaping @Sendable () -> String?,
        runner: any ProcessRunner,
        sqliteReader: T3SQLiteReader
    ) {
        self.binaryPathProvider = binaryPathProvider
        self.runner = runner
        self.sqliteReader = sqliteReader
    }

    public func fetch(now: Date) async -> Result<ProviderSnapshot, Error> {
        guard let binaryPath = binaryPathProvider() else {
            return .failure(GeminiProviderError.binaryNotFound)
        }

        async let quotaTask: Result<[QuotaWindow], Error> = {
            do {
                let result = try await runner.run(
                    executablePath: binaryPath,
                    arguments: ["--print", "/usage", "--output-format", "json"],
                    stdinData: nil,
                    timeoutSeconds: 15,
                    stopAfterReadingLineMatching: nil
                )
                guard result.exitCode == 0 else {
                    let stderrText = String(data: result.stderr, encoding: .utf8) ?? ""
                    return .failure(ProcessRunnerError.nonZeroExit(code: result.exitCode, stderr: stderrText))
                }
                let windows = try GeminiUsageParser.parseQuotaWindows(from: result.stdout)
                return .success(windows)
            } catch {
                return .failure(error)
            }
        }()

        async let tokenTask: TokenUsageSummary = Task.detached(priority: .utility) { [sqliteReader] in
            (try? sqliteReader.readAntigravityUsage(now: now))
                ?? TokenUsageSummary.emptySeries(endingOn: now)
        }.value

        let quotaResult = await quotaTask
        let tokenSummary = await tokenTask

        switch quotaResult {
        case .success(let windows):
            return .success(
                ProviderSnapshot(
                    id: .gemini,
                    displayName: ProviderID.gemini.defaultDisplayName,
                    planLabel: nil,
                    windows: windows,
                    tokens: tokenSummary,
                    fetchedAt: now,
                    isStale: false,
                    errorMessage: nil
                )
            )
        case .failure(let error):
            return .failure(error)
        }
    }
}
