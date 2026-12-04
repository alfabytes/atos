import Foundation
import SQLite3

public enum T3SQLiteReaderError: Error, Sendable, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            return "Failed to open T3 Code database: \(message)"
        case .prepareFailed(let message):
            return "Failed to query T3 Code database: \(message)"
        }
    }
}

public struct AntigravityUsageByAccount: Sendable, Equatable {
    public let combined: TokenUsageSummary
    public let byAccount: [String: TokenUsageSummary]

    public init(combined: TokenUsageSummary, byAccount: [String: TokenUsageSummary]) {
        self.combined = combined
        self.byAccount = byAccount
    }
}

public struct T3SQLiteReader: Sendable {
    public let databasePath: String

    public init(databasePath: String) {
        self.databasePath = databasePath
    }

    public static var defaultPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.t3/userdata/statev2.sqlite"
    }

    public func readAntigravityUsage(now: Date, calendar: Calendar = .current) throws -> TokenUsageSummary {
        try readAntigravityUsageByAccount(now: now, calendar: calendar).combined
    }

    public func readAntigravityUsageByAccount(
        now: Date,
        calendar: Calendar = .current
    ) throws -> AntigravityUsageByAccount {
        guard FileManager.default.fileExists(atPath: databasePath) else {
            return AntigravityUsageByAccount(
                combined: TokenUsageSummary.emptySeries(endingOn: now, calendar: calendar),
                byAccount: [:]
            )
        }

        var db: OpaquePointer?
        let openResult = sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil)
        guard openResult == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(openResult)"
            if let db { sqlite3_close(db) }
            throw T3SQLiteReaderError.openFailed(msg)
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 2_000)

        let todayStart = calendar.startOfDay(for: now)
        guard let sevenDayStart = calendar.date(byAdding: .day, value: -6, to: todayStart),
              let queryCutoff = calendar.date(byAdding: .day, value: -8, to: todayStart) else {
            return AntigravityUsageByAccount(
                combined: TokenUsageSummary.emptySeries(endingOn: now, calendar: calendar),
                byAccount: [:]
            )
        }

        let cutoffFormatter = ISO8601DateFormatter()
        cutoffFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let cutoffString = cutoffFormatter.string(from: queryCutoff)

        let sql = """
        SELECT
            pt.provider,
            t.completed_at,
            COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.inputTokens'), 0),
            COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.cachedInputTokens'), 0),
            COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.outputTokens'), 0),
            COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.reasoningTokens'), 0),
            COALESCE(json_extract(t.payload_json, '$.turnTokenUsage.models[0]'), r.model, 'unknown')
        FROM orchestration_v2_projection_provider_turns t
        JOIN orchestration_v2_projection_provider_threads pt
            ON t.provider_thread_id = pt.provider_thread_id
        LEFT JOIN (
            SELECT provider_thread_id, MAX(json_extract(payload_json, '$.modelSelection.model')) AS model
            FROM orchestration_v2_projection_runs
            GROUP BY provider_thread_id
        ) r ON t.provider_thread_id = r.provider_thread_id
        WHERE pt.provider LIKE 'antigravity%'
          AND t.status = 'completed'
          AND t.completed_at >= ?
          AND json_extract(t.payload_json, '$.turnTokenUsage') IS NOT NULL
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw T3SQLiteReaderError.prepareFailed(msg)
        }
        defer { sqlite3_finalize(stmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, cutoffString, -1, SQLITE_TRANSIENT)

        struct BucketAccumulator {
            var dayBuckets: [Date: (input: Int64, cached: Int64, output: Int64, reasoning: Int64)]
            var modelBuckets: [String: (today: Int64, sevenDay: Int64, cached: Int64, reasoning: Int64)] = [:]
            var todayTotal: Int64 = 0
            var sevenDayTotal: Int64 = 0

            init(orderedDays: [Date]) {
                var days: [Date: (input: Int64, cached: Int64, output: Int64, reasoning: Int64)] = [:]
                for day in orderedDays {
                    days[day] = (0, 0, 0, 0)
                }
                self.dayBuckets = days
            }

            mutating func record(
                dayStart: Date,
                isToday: Bool,
                modelName: String,
                input: Int64,
                cached: Int64,
                output: Int64,
                reasoning: Int64
            ) {
                let total = input + output
                sevenDayTotal += total
                if isToday {
                    todayTotal += total
                }
                if var bucket = dayBuckets[dayStart] {
                    bucket.input += input
                    bucket.cached += cached
                    bucket.output += output
                    bucket.reasoning += reasoning
                    dayBuckets[dayStart] = bucket
                }
                var modelEntry = modelBuckets[modelName] ?? (0, 0, 0, 0)
                modelEntry.sevenDay += total
                if isToday { modelEntry.today += total }
                modelEntry.cached += cached
                modelEntry.reasoning += reasoning
                modelBuckets[modelName] = modelEntry
            }

            func buildSummary(orderedDays: [Date], byProfile: [ProfileTokenBreakdown]) -> TokenUsageSummary {
                let dailySeries = orderedDays.map { day -> DailyTokenPoint in
                    let b = dayBuckets[day] ?? (0, 0, 0, 0)
                    return DailyTokenPoint(
                        dayStart: day,
                        totalTokens: b.input + b.output,
                        inputTokens: b.input,
                        cachedInputTokens: b.cached,
                        outputTokens: b.output,
                        reasoningTokens: b.reasoning
                    )
                }
                let byModel = modelBuckets
                    .map { name, stats in
                        ModelTokenBreakdown(
                            modelName: name,
                            todayTokens: stats.today,
                            sevenDayTokens: stats.sevenDay,
                            cachedInputTokens: stats.cached,
                            reasoningTokens: stats.reasoning
                        )
                    }
                    .sorted { $0.sevenDayTokens > $1.sevenDayTokens }
                return TokenUsageSummary(
                    todayTokens: todayTotal,
                    sevenDayTokens: sevenDayTotal,
                    dailySeries: dailySeries,
                    byModel: byModel,
                    byProfile: byProfile
                )
            }
        }

        var orderedDays: [Date] = []
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: -(6 - offset), to: todayStart) {
                orderedDays.append(day)
            }
        }

        var combinedAcc = BucketAccumulator(orderedDays: orderedDays)
        var perAccountAcc: [String: BucketAccumulator] = [:]
        var profileBuckets: [String: (today: Int64, sevenDay: Int64)] = [:]

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let providerCStr = sqlite3_column_text(stmt, 0),
                  let completedCStr = sqlite3_column_text(stmt, 1) else {
                continue
            }
            let profile = String(cString: providerCStr)
            let completedText = String(cString: completedCStr)
            guard let completedDate = isoFrac.date(from: completedText) ?? isoStd.date(from: completedText) else {
                continue
            }

            let dayStart = calendar.startOfDay(for: completedDate)
            guard dayStart >= sevenDayStart, dayStart <= todayStart else {
                continue
            }

            let input = max(0, sqlite3_column_int64(stmt, 2))
            let cached = max(0, sqlite3_column_int64(stmt, 3))
            let output = max(0, sqlite3_column_int64(stmt, 4))
            let reasoning = max(0, sqlite3_column_int64(stmt, 5))
            let total = input + output
            guard total > 0 else { continue }

            let modelName: String
            if let modelCStr = sqlite3_column_text(stmt, 6) {
                let candidate = String(cString: modelCStr)
                modelName = candidate.isEmpty ? "unknown" : candidate
            } else {
                modelName = "unknown"
            }

            let isToday = (dayStart == todayStart)
            combinedAcc.record(
                dayStart: dayStart,
                isToday: isToday,
                modelName: modelName,
                input: input,
                cached: cached,
                output: output,
                reasoning: reasoning
            )

            var accountAcc = perAccountAcc[profile] ?? BucketAccumulator(orderedDays: orderedDays)
            accountAcc.record(
                dayStart: dayStart,
                isToday: isToday,
                modelName: modelName,
                input: input,
                cached: cached,
                output: output,
                reasoning: reasoning
            )
            perAccountAcc[profile] = accountAcc

            var profileEntry = profileBuckets[profile] ?? (0, 0)
            profileEntry.sevenDay += total
            if isToday { profileEntry.today += total }
            profileBuckets[profile] = profileEntry
        }

        let byProfile = profileBuckets
            .map { name, stats in
                ProfileTokenBreakdown(
                    profileName: name,
                    todayTokens: stats.today,
                    sevenDayTokens: stats.sevenDay
                )
            }
            .sorted { $0.sevenDayTokens > $1.sevenDayTokens }

        let combined = combinedAcc.buildSummary(orderedDays: orderedDays, byProfile: byProfile)
        var byAccount: [String: TokenUsageSummary] = [:]
        for (profile, acc) in perAccountAcc {
            byAccount[profile] = acc.buildSummary(orderedDays: orderedDays, byProfile: [])
        }

        return AntigravityUsageByAccount(combined: combined, byAccount: byAccount)
    }
}
