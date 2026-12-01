import Foundation

public enum CodexProviderError: Error, Sendable, LocalizedError {
    case binaryNotFound

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "codex CLI not found (set codexBinaryPath override if installed elsewhere)"
        }
    }
}

public struct CodexProvider: UsageProvider {
    public let id: ProviderID = .codex

    private let binaryPathProvider: @Sendable () -> String?
    private let runner: any ProcessRunner
    private let scanner: CodexSessionScanner

    public init(
        binaryPathProvider: @escaping @Sendable () -> String?,
        runner: any ProcessRunner,
        scanner: CodexSessionScanner
    ) {
        self.binaryPathProvider = binaryPathProvider
        self.runner = runner
        self.scanner = scanner
    }

    public func fetch(now: Date) async -> Result<ProviderSnapshot, Error> {
        async let scanTask: CodexScanOutput = scanner.scan(now: now)

        let liveResult: Result<CodexQuotaResult, Error>
        if let binaryPath = binaryPathProvider() {
            let rpcInput = """
            {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"token-usage","version":"1.0"}}}
            {"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}
            """ + "\n"

            do {
                let procResult = try await runner.run(
                    executablePath: binaryPath,
                    arguments: ["-s", "read-only", "-a", "never", "app-server"],
                    stdinData: Data(rpcInput.utf8),
                    timeoutSeconds: 15,
                    stopAfterReadingLineMatching: { line in
                        Self.isRateLimitsResponseLine(line)
                    }
                )
                guard procResult.exitCode == 0 else {
                    let stderrText = String(data: procResult.stderr, encoding: .utf8) ?? ""
                    throw ProcessRunnerError.nonZeroExit(code: procResult.exitCode, stderr: stderrText)
                }
                let parsed = try CodexQuotaParser.parseAppServerStdout(procResult.stdout)
                liveResult = .success(parsed)
            } catch {
                liveResult = .failure(error)
            }
        } else {
            liveResult = .failure(CodexProviderError.binaryNotFound)
        }

        let scanOutput = await scanTask

        switch liveResult {
        case .success(let quota):
            return .success(
                ProviderSnapshot(
                    id: .codex,
                    displayName: ProviderID.codex.defaultDisplayName,
                    planLabel: quota.planLabel,
                    windows: quota.windows,
                    tokens: scanOutput.summary,
                    fetchedAt: now,
                    isStale: false,
                    errorMessage: nil
                )
            )
        case .failure(let error):
            if let fallback = scanOutput.latestFallbackQuota {
                return .success(
                    ProviderSnapshot(
                        id: .codex,
                        displayName: ProviderID.codex.defaultDisplayName,
                        planLabel: fallback.planLabel,
                        windows: fallback.windows,
                        tokens: scanOutput.summary,
                        fetchedAt: now,
                        isStale: true,
                        errorMessage: "Showing cached session limits (\(error.localizedDescription))"
                    )
                )
            }
            return .failure(error)
        }
    }

    static func isRateLimitsResponseLine(_ line: String) -> Bool {
        guard line.contains("\"id\""),
              let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? Int else {
            return false
        }
        return id == 2
    }
}
