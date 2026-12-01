import Foundation

public enum GeminiUsageParserError: Error, Sendable, LocalizedError {
    case invalidJSON
    case commandFailed(String)
    case missingGeminiGroup

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Invalid JSON from agy /usage"
        case .commandFailed(let detail):
            return "agy /usage failed: \(detail)"
        case .missingGeminiGroup:
            return "Gemini Models quota group missing from agy /usage"
        }
    }
}

public enum GeminiUsageParser {
    private struct RootPayload: Decodable {
        let status: String?
        let response: String?
        let command: CommandPayload?
    }

    private struct CommandPayload: Decodable {
        let name: String?
        let data: UsageDataPayload?
    }

    private struct UsageDataPayload: Decodable {
        let groups: [QuotaGroupPayload]?
    }

    private struct QuotaGroupPayload: Decodable {
        let name: String
        let buckets: [QuotaBucketPayload]
    }

    private struct QuotaBucketPayload: Decodable {
        let window: String
        let remainingFraction: Double
        let resetTime: String?

        enum CodingKeys: String, CodingKey {
            case window
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    public static func parseQuotaWindows(from jsonData: Data) throws -> [QuotaWindow] {
        guard let root = try? JSONDecoder().decode(RootPayload.self, from: jsonData) else {
            throw GeminiUsageParserError.invalidJSON
        }
        guard root.status == "SUCCESS" else {
            let reason = root.response ?? root.status ?? "unknown error"
            throw GeminiUsageParserError.commandFailed(reason)
        }
        guard let groups = root.command?.data?.groups,
              let geminiGroup = groups.first(where: { $0.name == "Gemini Models" }) else {
            throw GeminiUsageParserError.missingGeminiGroup
        }

        let windows: [QuotaWindow] = geminiGroup.buckets.compactMap { bucket in
            let kind: QuotaWindowKind
            switch bucket.window.lowercased() {
            case "weekly":
                kind = .weekly
            case "5h":
                kind = .fiveHour
            default:
                return nil
            }
            let percent = max(0, min(100, Int((bucket.remainingFraction * 100.0).rounded())))
            let resetsAt = parseISO8601Date(bucket.resetTime)
            return QuotaWindow(kind: kind, remainingPercent: percent, resetsAt: resetsAt)
        }

        return windows.sorted { $0.kind.sortOrder < $1.kind.sortOrder }
    }

    static func parseISO8601Date(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: string) {
            return date.timeIntervalSince1970 > 1 ? date : nil
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let date = standard.date(from: string) {
            return date.timeIntervalSince1970 > 1 ? date : nil
        }
        return nil
    }
}
