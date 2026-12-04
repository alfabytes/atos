import Foundation

public enum GeminiProviderError: Error, Sendable, LocalizedError {
    case binaryNotFound
    case allAccountsFailed(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "agy CLI not found (set agyBinaryPath override if installed elsewhere)"
        case .allAccountsFailed(let detail):
            return detail
        }
    }
}

public struct GeminiProvider: UsageProvider {
    public let id: ProviderID = .gemini

    private let binaryPathProvider: @Sendable () -> String?
    private let runner: any ProcessRunner
    private let sqliteReader: T3SQLiteReader
    private let accountsProvider: @Sendable () -> [GeminiAccountProfile]

    public init(
        binaryPathProvider: @escaping @Sendable () -> String?,
        runner: any ProcessRunner,
        sqliteReader: T3SQLiteReader,
        accountsProvider: @escaping @Sendable () -> [GeminiAccountProfile] = { [] }
    ) {
        self.binaryPathProvider = binaryPathProvider
        self.runner = runner
        self.sqliteReader = sqliteReader
        self.accountsProvider = accountsProvider
    }

    public func fetch(now: Date) async -> Result<ProviderSnapshot, Error> {
        guard let binaryPath = binaryPathProvider() else {
            return .failure(GeminiProviderError.binaryNotFound)
        }

        let accounts = accountsProvider()
        if accounts.isEmpty {
            return await fetchSingleDefaultAccount(binaryPath: binaryPath, now: now)
        }
        return await fetchMultiAccounts(binaryPath: binaryPath, accounts: accounts, now: now)
    }

    private func fetchSingleDefaultAccount(binaryPath: String, now: Date) async -> Result<ProviderSnapshot, Error> {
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

    private func fetchMultiAccounts(
        binaryPath: String,
        accounts: [GeminiAccountProfile],
        now: Date
    ) async -> Result<ProviderSnapshot, Error> {
        async let tokenSplitTask: AntigravityUsageByAccount = Task.detached(priority: .utility) { [sqliteReader] in
            (try? sqliteReader.readAntigravityUsageByAccount(now: now))
                ?? AntigravityUsageByAccount(
                    combined: TokenUsageSummary.emptySeries(endingOn: now),
                    byAccount: [:]
                )
        }.value

        let runner = self.runner
        let rawResults: [String: Result<[QuotaWindow], Error>] = await withTaskGroup(
            of: (String, Result<[QuotaWindow], Error>).self
        ) { group in
            for account in accounts {
                group.addTask {
                    do {
                        let result = try await runner.run(
                            executablePath: binaryPath,
                            arguments: [
                                "--gemini_dir=\(account.geminiDirName)",
                                "--app_data_dir=antigravity-acp",
                                "usage",
                                "--json"
                            ],
                            environmentOverrides: [
                                "HOME": account.providersRootPath,
                                "AGY_ACP_FORCE_FILE_STORAGE": "1",
                                "GEMINI_HOME": nil,
                                "ANTIGRAVITY_APP_DATA_DIR": nil
                            ],
                            stdinData: nil,
                            timeoutSeconds: 15,
                            stopAfterReadingLineMatching: nil
                        )
                        guard result.exitCode == 0 else {
                            let stderrText = String(data: result.stderr, encoding: .utf8) ?? ""
                            let stdoutText = String(data: result.stdout, encoding: .utf8) ?? ""
                            let rawError = stderrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? stdoutText
                                : stderrText
                            return (account.id, .failure(ProcessRunnerError.nonZeroExit(code: result.exitCode, stderr: rawError)))
                        }
                        let windows = try GeminiUsageParser.parseQuotaWindows(from: result.stdout)
                        return (account.id, .success(windows))
                    } catch {
                        return (account.id, .failure(error))
                    }
                }
            }

            var collected: [String: Result<[QuotaWindow], Error>] = [:]
            for await (accountID, result) in group {
                collected[accountID] = result
            }
            return collected
        }

        let tokenSplit = await tokenSplitTask
        let displayNamesByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.displayName) })

        let accountSnapshots: [AccountQuotaSnapshot] = accounts.map { account in
            let accountTokens = tokenSplit.byAccount[account.id] ?? TokenUsageSummary.emptySeries(endingOn: now)
            switch rawResults[account.id] {
            case .success(let windows):
                return AccountQuotaSnapshot(
                    id: account.id,
                    displayName: account.displayName,
                    windows: windows,
                    tokens: accountTokens,
                    errorMessage: nil
                )
            case .failure(let error):
                return AccountQuotaSnapshot(
                    id: account.id,
                    displayName: account.displayName,
                    windows: [],
                    tokens: accountTokens,
                    errorMessage: Self.sanitizeAccountError(error)
                )
            case nil:
                return AccountQuotaSnapshot(
                    id: account.id,
                    displayName: account.displayName,
                    windows: [],
                    tokens: accountTokens,
                    errorMessage: "Quota unavailable"
                )
            }
        }

        let workingAccounts = accountSnapshots.filter { !$0.windows.isEmpty }
        guard let primaryAccount = workingAccounts.first else {
            let firstError = accountSnapshots.compactMap(\.errorMessage).first ?? "Quota unavailable"
            return .failure(GeminiProviderError.allAccountsFailed(firstError))
        }

        let relabeledProfiles = tokenSplit.combined.byProfile.map { entry in
            ProfileTokenBreakdown(
                profileName: displayNamesByID[entry.profileName] ?? entry.profileName,
                todayTokens: entry.todayTokens,
                sevenDayTokens: entry.sevenDayTokens
            )
        }
        let combinedTokens = TokenUsageSummary(
            todayTokens: tokenSplit.combined.todayTokens,
            sevenDayTokens: tokenSplit.combined.sevenDayTokens,
            dailySeries: tokenSplit.combined.dailySeries,
            byModel: tokenSplit.combined.byModel,
            byProfile: relabeledProfiles
        )

        return .success(
            ProviderSnapshot(
                id: .gemini,
                displayName: ProviderID.gemini.defaultDisplayName,
                planLabel: accounts.count == 1 ? accounts[0].displayName : nil,
                windows: primaryAccount.windows,
                tokens: combinedTokens,
                accounts: accountSnapshots,
                fetchedAt: now,
                isStale: false,
                errorMessage: nil
            )
        )
    }

    static func sanitizeAccountError(_ error: Error) -> String {
        let raw: String
        if case ProcessRunnerError.nonZeroExit(_, let stderr) = error {
            raw = stderr
        } else {
            raw = error.localizedDescription
        }
        let firstLine = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)

        if firstLine.hasPrefix("Error: ") {
            return String(firstLine.dropFirst("Error: ".count))
        }
        return firstLine.isEmpty ? "Quota unavailable" : firstLine
    }
}
