import Foundation

public typealias HTTPDataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

public enum URLSessionHTTPFetcher {
    public static let live: HTTPDataFetcher = { request in
        var req = request
        if req.timeoutInterval <= 0 || req.timeoutInterval == 60 {
            req.timeoutInterval = 12
        }
        return try await URLSession.shared.data(for: req)
    }
}
