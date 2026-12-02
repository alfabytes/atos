import Foundation

public enum CustomAPIUsageError: Error, LocalizedError, Equatable {
    case missingEndpointURL
    case invalidEndpointURL
    case invalidResponse
    case httpError(Int)
    case malformedJSON
    case noMetricsFound

    public var errorDescription: String? {
        switch self {
        case .missingEndpointURL:
            return "Configure a balance endpoint URL in Edit"
        case .invalidEndpointURL:
            return "Endpoint URL must start with https:// or http://"
        case .invalidResponse:
            return "Invalid HTTP response"
        case .httpError(let status):
            return "HTTP \(status)"
        case .malformedJSON:
            return "Response is not valid JSON"
        case .noMetricsFound:
            return "No numbers found at configured JSON paths"
        }
    }
}

public enum JSONPathExtractor {
    public static func extractDouble(from root: Any, path: String) -> Double? {
        guard let leaf = walk(root: root, path: path) else { return nil }
        if let number = leaf as? NSNumber {
            // Avoid coercing JSON booleans (NSNumber wrapping Bool) into 0/1.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            return number.doubleValue
        }
        if let string = leaf as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(trimmed)
        }
        return nil
    }

    private static func walk(root: Any, path: String) -> Any? {
        let segments = path
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".")
            .map(String.init)
        guard !segments.isEmpty else { return nil }

        var current: Any = root
        for segment in segments {
            if let dict = current as? [String: Any], let next = dict[segment] {
                current = next
            } else if let array = current as? [Any], let index = Int(segment), array.indices.contains(index) {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }
}

public enum CustomAPIUsageProvider {
    public static func fetch(
        config: APIProviderConfig,
        apiKey: String?,
        now: Date = Date(),
        fetcher: HTTPDataFetcher = URLSessionHTTPFetcher.live
    ) async -> Result<APIUsageSnapshot, Error> {
        let trimmedURL = config.endpointURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else {
            return .failure(CustomAPIUsageError.missingEndpointURL)
        }
        guard let url = URL(string: trimmedURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return .failure(CustomAPIUsageError.invalidEndpointURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if let rawKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawKey.isEmpty {
            let headerName = config.authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !headerName.isEmpty {
                request.setValue("\(config.authHeaderPrefix)\(rawKey)", forHTTPHeaderField: headerName)
            }
        }

        do {
            let (data, response) = try await fetcher(request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(CustomAPIUsageError.invalidResponse)
            }
            guard (200...299).contains(http.statusCode) else {
                return .failure(CustomAPIUsageError.httpError(http.statusCode))
            }
            let snapshot = try parseResponse(data: data, config: config, now: now)
            return .success(snapshot)
        } catch {
            return .failure(error)
        }
    }

    public static func parseResponse(
        data: Data,
        config: APIProviderConfig,
        now: Date
    ) throws -> APIUsageSnapshot {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CustomAPIUsageError.malformedJSON
        }

        let remaining = JSONPathExtractor.extractDouble(from: json, path: config.remainingJSONPath)
        let limit = JSONPathExtractor.extractDouble(from: json, path: config.limitJSONPath)
        let today = JSONPathExtractor.extractDouble(from: json, path: config.todaySpendJSONPath)
        let sevenDay = JSONPathExtractor.extractDouble(from: json, path: config.sevenDaySpendJSONPath)
        let thirtyDay = JSONPathExtractor.extractDouble(from: json, path: config.thirtyDaySpendJSONPath)
        let total = JSONPathExtractor.extractDouble(from: json, path: config.totalSpendJSONPath)

        guard remaining != nil || limit != nil || today != nil || sevenDay != nil || thirtyDay != nil || total != nil else {
            throw CustomAPIUsageError.noMetricsFound
        }

        return APIUsageSnapshot(
            id: config.id,
            name: config.name,
            shortTag: config.normalizedShortTag,
            kind: config.kind,
            currency: config.currency,
            remainingCredits: remaining,
            totalLimit: limit,
            todaySpend: today,
            sevenDaySpend: sevenDay,
            thirtyDaySpend: thirtyDay,
            totalSpend: total,
            limitResetLabel: nil,
            keyLabel: nil,
            fetchedAt: now,
            isStale: false,
            errorMessage: nil
        )
    }
}
