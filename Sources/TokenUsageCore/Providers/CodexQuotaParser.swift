import Foundation

public struct CodexQuotaResult: Sendable, Equatable {
    public let planLabel: String?
    public let windows: [QuotaWindow]

    public init(planLabel: String?, windows: [QuotaWindow]) {
        self.planLabel = planLabel
        self.windows = windows.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
    }
}

public enum CodexQuotaParserError: Error, Sendable, LocalizedError {
    case missingRateLimitsResponse
    case invalidRateLimitsPayload(String)

    public var errorDescription: String? {
        switch self {
        case .missingRateLimitsResponse:
            return "codex app-server did not return rateLimits response"
        case .invalidRateLimitsPayload(let message):
            return "Invalid Codex rateLimits payload: \(message)"
        }
    }
}

public enum CodexQuotaParser {
    private struct RPCEnvelope: Decodable {
        let id: Int?
        let result: RateLimitsResult?
        let error: RPCError?
    }

    private struct RPCError: Decodable {
        let message: String?
    }

    private struct RateLimitsResult: Decodable {
        let rateLimits: RateLimitsObject?
    }

    private struct RateLimitsObject: Decodable {
        let planType: String?
        let primary: RateLimitWindowObject?
        let secondary: RateLimitWindowObject?
    }

    private struct RateLimitWindowObject: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int
        let resetsAt: Int?
    }

    public static func parseAppServerStdout(_ data: Data) throws -> CodexQuotaResult {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CodexQuotaParserError.invalidRateLimitsPayload("non-UTF8 stdout")
        }

        let decoder = JSONDecoder()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, let lineData = line.data(using: .utf8) else { continue }
            guard let envelope = try? decoder.decode(RPCEnvelope.self, from: lineData) else { continue }
            guard envelope.id == 2 else { continue }

            if let rpcError = envelope.error {
                throw CodexQuotaParserError.invalidRateLimitsPayload(rpcError.message ?? "RPC error")
            }
            guard let limits = envelope.result?.rateLimits else {
                throw CodexQuotaParserError.invalidRateLimitsPayload("missing rateLimits object")
            }

            var windows: [QuotaWindow] = []
            for entry in [limits.primary, limits.secondary].compactMap({ $0 }) {
                if let mapped = makeQuotaWindow(
                    usedPercent: entry.usedPercent,
                    windowMinutes: entry.windowDurationMins,
                    resetsAtEpoch: entry.resetsAt
                ) {
                    windows.append(mapped)
                }
            }

            return CodexQuotaResult(
                planLabel: formatPlanLabel(limits.planType),
                windows: windows
            )
        }

        throw CodexQuotaParserError.missingRateLimitsResponse
    }

    public static func parseFallbackRateLimitsJSON(_ object: [String: Any]) -> CodexQuotaResult? {
        let planType = object["plan_type"] as? String
        var windows: [QuotaWindow] = []

        for key in ["primary", "secondary"] {
            guard let windowDict = object[key] as? [String: Any] else { continue }
            guard let usedPercent = doubleValue(windowDict["used_percent"]),
                  let windowMinutes = intValue(windowDict["window_minutes"]) else {
                continue
            }
            let resetsAt = intValue(windowDict["resets_at"])
            if let mapped = makeQuotaWindow(
                usedPercent: usedPercent,
                windowMinutes: windowMinutes,
                resetsAtEpoch: resetsAt
            ) {
                windows.append(mapped)
            }
        }

        guard !windows.isEmpty else { return nil }
        return CodexQuotaResult(planLabel: formatPlanLabel(planType), windows: windows)
    }

    private static func makeQuotaWindow(
        usedPercent: Double,
        windowMinutes: Int,
        resetsAtEpoch: Int?
    ) -> QuotaWindow? {
        let kind: QuotaWindowKind
        if windowMinutes <= 360 {
            kind = .fiveHour
        } else if windowMinutes >= 1_440 {
            kind = .weekly
        } else {
            return nil
        }

        let remaining = max(0, min(100, Int((100.0 - usedPercent).rounded())))
        let resetsAt: Date? = {
            guard let resetsAtEpoch, resetsAtEpoch > 1 else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(resetsAtEpoch))
        }()

        return QuotaWindow(kind: kind, remainingPercent: remaining, resetsAt: resetsAt)
    }

    private static func formatPlanLabel(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst().lowercased()
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let d = value as? Double { return Int(d) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }
}
