import Foundation

public struct CodexScanOutput: Sendable, Equatable {
    public let summary: TokenUsageSummary
    public let latestFallbackQuota: CodexQuotaResult?

    public init(summary: TokenUsageSummary, latestFallbackQuota: CodexQuotaResult?) {
        self.summary = summary
        self.latestFallbackQuota = latestFallbackQuota
    }
}

public actor CodexSessionScanner {
    private struct FileEvent: Sendable {
        let timestamp: Date
        let model: String
        let inputTokens: Int64
        let cachedInputTokens: Int64
        let outputTokens: Int64
        let reasoningTokens: Int64
    }

    private struct CachedFileSummary: Sendable {
        let mtime: Date
        let fileSize: UInt64
        let events: [FileEvent]
        let latestRateLimit: (timestamp: Date, quota: CodexQuotaResult)?
    }

    public let sessionsRootPath: String
    private var cache: [String: CachedFileSummary] = [:]

    public init(sessionsRootPath: String) {
        self.sessionsRootPath = sessionsRootPath
    }

    public static var defaultSessionsPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.codex/sessions"
    }

    public func scan(now: Date, calendar: Calendar = .current) -> CodexScanOutput {
        let todayStart = calendar.startOfDay(for: now)
        guard let sevenDayStart = calendar.date(byAdding: .day, value: -6, to: todayStart),
              let fileCutoff = calendar.date(byAdding: .day, value: -8, to: todayStart) else {
            return CodexScanOutput(
                summary: TokenUsageSummary.emptySeries(endingOn: now, calendar: calendar),
                latestFallbackQuota: nil
            )
        }

        let rootURL = URL(fileURLWithPath: sessionsRootPath)
        guard FileManager.default.fileExists(atPath: sessionsRootPath) else {
            return CodexScanOutput(
                summary: TokenUsageSummary.emptySeries(endingOn: now, calendar: calendar),
                latestFallbackQuota: nil
            )
        }

        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return CodexScanOutput(
                summary: TokenUsageSummary.emptySeries(endingOn: now, calendar: calendar),
                latestFallbackQuota: nil
            )
        }

        var activePaths = Set<String>()
        var allSummaries: [CachedFileSummary] = []

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "jsonl" else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let mtime = values.contentModificationDate else {
                continue
            }
            guard mtime >= fileCutoff else { continue }

            let size = UInt64(values.fileSize ?? 0)
            let path = fileURL.path
            activePaths.insert(path)

            if let cached = cache[path], cached.mtime == mtime, cached.fileSize == size {
                allSummaries.append(cached)
            } else {
                let parsed = Self.parseRolloutFile(at: fileURL, mtime: mtime, fileSize: size)
                cache[path] = parsed
                allSummaries.append(parsed)
            }
        }

        // Evict deleted or expired files from cache
        cache = cache.filter { activePaths.contains($0.key) }

        var orderedDays: [Date] = []
        var dayBuckets: [Date: (input: Int64, cached: Int64, output: Int64, reasoning: Int64)] = [:]
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: -(6 - offset), to: todayStart) {
                orderedDays.append(day)
                dayBuckets[day] = (0, 0, 0, 0)
            }
        }

        var modelBuckets: [String: (today: Int64, sevenDay: Int64, cached: Int64, reasoning: Int64)] = [:]
        var todayTotal: Int64 = 0
        var sevenDayTotal: Int64 = 0
        var newestQuota: (timestamp: Date, quota: CodexQuotaResult)?

        for summary in allSummaries {
            if let candidate = summary.latestRateLimit {
                if newestQuota == nil || candidate.timestamp > newestQuota!.timestamp {
                    newestQuota = candidate
                }
            }

            for event in summary.events {
                let dayStart = calendar.startOfDay(for: event.timestamp)
                guard dayStart >= sevenDayStart, dayStart <= todayStart else { continue }

                let total = event.inputTokens + event.outputTokens
                guard total > 0 else { continue }

                let isToday = (dayStart == todayStart)
                sevenDayTotal += total
                if isToday {
                    todayTotal += total
                }

                if var bucket = dayBuckets[dayStart] {
                    bucket.input += event.inputTokens
                    bucket.cached += event.cachedInputTokens
                    bucket.output += event.outputTokens
                    bucket.reasoning += event.reasoningTokens
                    dayBuckets[dayStart] = bucket
                }

                var modelEntry = modelBuckets[event.model] ?? (0, 0, 0, 0)
                modelEntry.sevenDay += total
                if isToday { modelEntry.today += total }
                modelEntry.cached += event.cachedInputTokens
                modelEntry.reasoning += event.reasoningTokens
                modelBuckets[event.model] = modelEntry
            }
        }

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

        let tokenSummary = TokenUsageSummary(
            todayTokens: todayTotal,
            sevenDayTokens: sevenDayTotal,
            dailySeries: dailySeries,
            byModel: byModel,
            byProfile: []
        )

        return CodexScanOutput(
            summary: tokenSummary,
            latestFallbackQuota: newestQuota?.quota
        )
    }

    private struct UsageTuple {
        let input: Int64
        let cached: Int64
        let output: Int64
        let reasoning: Int64
        let total: Int64
    }

    private static func parseRolloutFile(at url: URL, mtime: Date, fileSize: UInt64) -> CachedFileSummary {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return CachedFileSummary(mtime: mtime, fileSize: fileSize, events: [], latestRateLimit: nil)
        }
        defer { try? handle.close() }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoStd = ISO8601DateFormatter()
        isoStd.formatOptions = [.withInternetDateTime]

        var currentModel = "codex"
        var previousTotal: UsageTuple?
        var events: [FileEvent] = []
        var latestRateLimit: (timestamp: Date, quota: CodexQuotaResult)?

        let chunkSize = 64 * 1024
        var buffer = Data()

        func processLine(_ lineData: Data) {
            guard !lineData.isEmpty, let line = String(data: lineData, encoding: .utf8) else { return }
            // Fast pre-filter before JSON parsing
            guard line.contains("\"token_count\"") || line.contains("\"turn_context\"") else { return }
            guard let rawObj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let type = rawObj["type"] as? String,
                  let payload = rawObj["payload"] as? [String: Any] else {
                return
            }

            if type == "turn_context" {
                if let model = payload["model"] as? String, !model.isEmpty {
                    currentModel = model
                }
                return
            }

            guard type == "event_msg", (payload["type"] as? String) == "token_count" else { return }

            let timestamp: Date
            if let tsString = rawObj["timestamp"] as? String,
               let parsedDate = isoFrac.date(from: tsString) ?? isoStd.date(from: tsString) {
                timestamp = parsedDate
            } else {
                timestamp = mtime
            }

            if let rlDict = payload["rate_limits"] as? [String: Any],
               let quota = CodexQuotaParser.parseFallbackRateLimitsJSON(rlDict) {
                if latestRateLimit == nil || timestamp >= latestRateLimit!.timestamp {
                    latestRateLimit = (timestamp, quota)
                }
            }

            guard let info = payload["info"] as? [String: Any] else { return }
            let totalUsage = parseUsageTuple(info["total_token_usage"] as? [String: Any])
            let lastUsage = parseUsageTuple(info["last_token_usage"] as? [String: Any])

            let delta: UsageTuple?
            if let totalUsage {
                if let prev = previousTotal {
                    if totalUsage.total > prev.total {
                        delta = UsageTuple(
                            input: max(0, totalUsage.input - prev.input),
                            cached: max(0, totalUsage.cached - prev.cached),
                            output: max(0, totalUsage.output - prev.output),
                            reasoning: max(0, totalUsage.reasoning - prev.reasoning),
                            total: max(0, totalUsage.total - prev.total)
                        )
                    } else if totalUsage.total == prev.total {
                        delta = nil
                    } else {
                        // Cumulative counter reset (e.g., after session compaction)
                        delta = lastUsage ?? totalUsage
                    }
                } else {
                    delta = lastUsage ?? totalUsage
                }
                previousTotal = totalUsage
            } else {
                delta = lastUsage
            }

            if let delta, (delta.input + delta.output) > 0 {
                events.append(
                    FileEvent(
                        timestamp: timestamp,
                        model: currentModel,
                        inputTokens: delta.input,
                        cachedInputTokens: delta.cached,
                        outputTokens: delta.output,
                        reasoningTokens: delta.reasoning
                    )
                )
            }
        }

        while true {
            let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let nlIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nlIndex)
                buffer.removeSubrange(buffer.startIndex...nlIndex)
                processLine(lineData)
            }
        }
        if !buffer.isEmpty {
            processLine(buffer)
        }

        return CachedFileSummary(
            mtime: mtime,
            fileSize: fileSize,
            events: events,
            latestRateLimit: latestRateLimit
        )
    }

    private static func parseUsageTuple(_ dict: [String: Any]?) -> UsageTuple? {
        guard let dict else { return nil }
        let input = int64Value(dict["input_tokens"])
        let cached = int64Value(dict["cached_input_tokens"])
        let output = int64Value(dict["output_tokens"])
        let reasoning = int64Value(dict["reasoning_output_tokens"])
        let rawTotal = int64Value(dict["total_tokens"])
        let total = rawTotal > 0 ? rawTotal : (input + output)
        return UsageTuple(input: input, cached: cached, output: output, reasoning: reasoning, total: total)
    }

    private static func int64Value(_ value: Any?) -> Int64 {
        if let i = value as? Int64 { return max(0, i) }
        if let i = value as? Int { return max(0, Int64(i)) }
        if let d = value as? Double { return max(0, Int64(d)) }
        if let n = value as? NSNumber { return max(0, n.int64Value) }
        return 0
    }
}
