import AppKit
import Charts
import SwiftUI
import TokenUsageCore

extension QuotaHealth {
    func swiftUIColor(providerDefault: Color) -> Color {
        switch self {
        case .healthy:
            return providerDefault
        case .warning:
            return Color.orange
        case .critical:
            return Color.red
        case .unavailable:
            return Color.secondary
        }
    }

    var statusBarNSColor: NSColor {
        switch self {
        case .healthy:
            return .labelColor
        case .warning:
            return .systemOrange
        case .critical:
            return .systemRed
        case .unavailable:
            return .secondaryLabelColor
        }
    }
}

extension ProviderID {
    var accentColor: Color {
        switch self {
        case .gemini:
            return Color(red: 0.29, green: 0.87, blue: 0.50)
        case .codex:
            return Color(red: 0.38, green: 0.65, blue: 0.98)
        }
    }
}

struct CircularProgressRingView: View {
    let remainingPercent: Int
    let tint: Color

    private var progress: Double {
        Double(max(0, min(100, remainingPercent))) / 100.0
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.14), lineWidth: 2.6)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel("\(remainingPercent) percent remaining")
    }
}

struct TokenSparklineView: View {
    let points: [DailyTokenPoint]
    let accentColor: Color

    private var peakDailyTokens: Int64 {
        points.map(\.totalTokens).max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("7-day tokens")
                Spacer()
                Text("peak \(UsageFormatters.formatTokenCount(peakDailyTokens))/d")
            }
            .font(.system(size: 10, weight: .regular, design: .monospaced))
            .foregroundStyle(.secondary)

            Chart(points) { point in
                AreaMark(
                    x: .value("Day", point.dayStart),
                    y: .value("Tokens", point.totalTokens)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    LinearGradient(
                        colors: [accentColor.opacity(0.32), accentColor.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value("Day", point.dayStart),
                    y: .value("Tokens", point.totalTokens)
                )
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .foregroundStyle(accentColor)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartLegend(.hidden)
            .chartYScale(domain: 0...max(1, peakDailyTokens))
            .frame(height: 46)
        }
        .padding(.top, 2)
    }
}
