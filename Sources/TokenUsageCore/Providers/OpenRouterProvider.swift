import Foundation

public enum OpenRouterProviderError: Error, LocalizedError, Equatable {
    case missingAPIKey
    case invalidResponse
    case httpError(Int, String?)
    case malformedPayload(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Add an OpenRouter API key (or set OPENROUTER_API_KEY)"
        case .invalidResponse:
            return "Invalid HTTP response from OpenRouter"
        case .httpError(let status, let detail):
            if let detail, !detail.isEmpty {
                return "OpenRouter HTTP \(status): \(detail)"
            }
            return "OpenRouter HTTP \(status)"
        case .malformedPayload(let detail):
            return "Invalid OpenRouter JSON: \(detail)"
        }
    }
}

public enum OpenRouterProvider {
    public static let keyEndpoint = URL(string: "https://openrouter.ai/api/v1/key")!
    public static let creditsEndpoint = URL(string: "https://openrouter.ai/api/v1/credits")!

    private struct KeyEnvelope: Decodable {
        struct KeyData: Decodable {
            let label: String?
            let name: String?
            let limit: Double?
            let limitRemaining: Double?
            let limitReset: String?
            let usage: Double?
            let usageDaily: Double?
            let usageWeekly: Double?
            let usageMonthly: Double?

            enum CodingKeys: String, CodingKey {
                case label
                case name
                case limit
                case limitRemaining = "limit_remaining"
                case limitReset = "limit_reset"
                case usage
                case usageDaily = "usage_daily"
                case usageWeekly = "usage_weekly"
                case usageMonthly = "usage_monthly"
            }
        }

        let data: KeyData
    }

    private struct CreditsEnvelope: Decodable {
        struct CreditsData: Decodable {
            let totalCredits: Double
            let totalUsage: Double

            enum CodingKeys: String, CodingKey {
                case totalCredits = "total_credits"
                case totalUsage = "total_usage"
            }
        }

        let data: CreditsData
    }

    public static func fetch(
        config: APIProviderConfig,
        apiKey: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        now: Date = Date(),
        fetcher: HTTPDataFetcher = URLSessionHTTPFetcher.live
    ) async -> Result<APIUsageSnapshot, Error> {
        let resolvedKey = resolveAPIKey(explicitKey: apiKey, environment: environment)
        guard let resolvedKey else {
            return .failure(OpenRouterProviderError.missingAPIKey)
        }

        do {
            let keyRequest = makeAuthorizedRequest(url: keyEndpoint, apiKey: resolvedKey)
            let (keyData, keyResponse) = try await fetcher(keyRequest)
            guard let httpResponse = keyResponse as? HTTPURLResponse else {
                return .failure(OpenRouterProviderError.invalidResponse)
            }

            if (200...299).contains(httpResponse.statusCode) {
                let snapshot = try parseKeyResponse(data: keyData, config: config, now: now)
                return .success(snapshot)
            }

            // Provisioning/Management keys cannot inspect /key and instead use /credits.
            if httpResponse.statusCode == 401 || httpResponse.statusCode == 403 {
                let creditsRequest = makeAuthorizedRequest(url: creditsEndpoint, apiKey: resolvedKey)
                let (creditsData, creditsResponse) = try await fetcher(creditsRequest)
                if let creditsHTTP = creditsResponse as? HTTPURLResponse,
                   (200...299).contains(creditsHTTP.statusCode) {
                    let snapshot = try parseCreditsResponse(data: creditsData, config: config, now: now)
                    return .success(snapshot)
                }
            }

            return .failure(OpenRouterProviderError.httpError(
                httpResponse.statusCode,
                extractErrorMessage(from: keyData)
            ))
        } catch {
            return .failure(error)
        }
    }

    public static func parseKeyResponse(
        data: Data,
        config: APIProviderConfig,
        now: Date
    ) throws -> APIUsageSnapshot {
        let envelope: KeyEnvelope
        do {
            envelope = try JSONDecoder().decode(KeyEnvelope.self, from: data)
        } catch {
            throw OpenRouterProviderError.malformedPayload(error.localizedDescription)
        }

        let payload = envelope.data
        let resolvedRemaining: Double?
        if let explicitRemaining = payload.limitRemaining {
            resolvedRemaining = max(0, explicitRemaining)
        } else if let limit = payload.limit, let usage = payload.usage {
            resolvedRemaining = max(0, limit - usage)
        } else {
            resolvedRemaining = nil
        }

        return APIUsageSnapshot(
            id: config.id,
            name: config.name,
            shortTag: config.normalizedShortTag,
            kind: config.kind,
            currency: config.currency,
            remainingCredits: resolvedRemaining,
            totalLimit: payload.limit,
            todaySpend: payload.usageDaily,
            sevenDaySpend: payload.usageWeekly,
            thirtyDaySpend: payload.usageMonthly,
            totalSpend: payload.usage,
            limitResetLabel: payload.limitReset,
            keyLabel: payload.name ?? payload.label,
            fetchedAt: now,
            isStale: false,
            errorMessage: nil
        )
    }

    public static func parseCreditsResponse(
        data: Data,
        config: APIProviderConfig,
        now: Date
    ) throws -> APIUsageSnapshot {
        let envelope: CreditsEnvelope
        do {
            envelope = try JSONDecoder().decode(CreditsEnvelope.self, from: data)
        } catch {
            throw OpenRouterProviderError.malformedPayload(error.localizedDescription)
        }

        let payload = envelope.data
        let remaining = max(0, payload.totalCredits - payload.totalUsage)

        return APIUsageSnapshot(
            id: config.id,
            name: config.name,
            shortTag: config.normalizedShortTag,
            kind: config.kind,
            currency: config.currency,
            remainingCredits: remaining,
            totalLimit: payload.totalCredits,
            todaySpend: nil,
            sevenDaySpend: nil,
            thirtyDaySpend: nil,
            totalSpend: payload.totalUsage,
            limitResetLabel: nil,
            keyLabel: "Account Credits",
            fetchedAt: now,
            isStale: false,
            errorMessage: nil
        )
    }

    static func resolveAPIKey(explicitKey: String?, environment: [String: String]) -> String? {
        if let explicit = explicitKey?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        if let env = environment["OPENROUTER_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            return env
        }
        return nil
    }

    private static func makeAuthorizedRequest(url: URL, apiKey: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        return req
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
            return msg
        }
        if let msg = root["message"] as? String {
            return msg
        }
        return nil
    }
}
