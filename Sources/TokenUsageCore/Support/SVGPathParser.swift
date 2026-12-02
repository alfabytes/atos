import CoreGraphics
import Foundation

public enum BrandLogoSVG {
    public static let viewBoxSize: CGFloat = 24

    public static let geminiPathData =
        "M12 0C12 6.627 17.373 12 24 12C17.373 12 12 17.373 12 24C12 17.373 6.627 12 0 12C6.627 12 12 6.627 12 0Z"

    public static let openAIPathData =
        "M22.282 9.821a6 6 0 0 0-.516-4.91a6.05 6.05 0 0 0-6.51-2.9A6.065 6.065 0 0 0 4.981 4.18a6 6 0 0 0-3.998 2.9a6.05 6.05 0 0 0 .743 7.097a5.98 5.98 0 0 0 .51 4.911a6.05 6.05 0 0 0 6.515 2.9A6 6 0 0 0 13.26 24a6.06 6.06 0 0 0 5.772-4.206a6 6 0 0 0 3.997-2.9a6.06 6.06 0 0 0-.747-7.073M13.26 22.43a4.48 4.48 0 0 1-2.876-1.04l.141-.081l4.779-2.758a.8.8 0 0 0 .392-.681v-6.737l2.02 1.168a.07.07 0 0 1 .038.052v5.583a4.504 4.504 0 0 1-4.494 4.494M3.6 18.304a4.47 4.47 0 0 1-.535-3.014l.142.085l4.783 2.759a.77.77 0 0 0 .78 0l5.843-3.369v2.332a.08.08 0 0 1-.033.062L9.74 19.95a4.5 4.5 0 0 1-6.14-1.646M2.34 7.896a4.5 4.5 0 0 1 2.366-1.973V11.6a.77.77 0 0 0 .388.677l5.815 3.354l-2.02 1.168a.08.08 0 0 1-.071 0l-4.83-2.786A4.504 4.504 0 0 1 2.34 7.872zm16.597 3.855l-5.833-3.387L15.119 7.2a.08.08 0 0 1 .071 0l4.83 2.791a4.494 4.494 0 0 1-.676 8.105v-5.678a.79.79 0 0 0-.407-.667m2.01-3.023l-.141-.085l-4.774-2.782a.78.78 0 0 0-.785 0L9.409 9.23V6.897a.07.07 0 0 1 .028-.061l4.83-2.787a4.5 4.5 0 0 1 6.68 4.66zm-12.64 4.135l-2.02-1.164a.08.08 0 0 1-.038-.057V6.075a4.5 4.5 0 0 1 7.375-3.453l-.142.08L8.704 5.46a.8.8 0 0 0-.393.681zm1.097-2.365l2.602-1.5l2.607 1.5v2.999l-2.597 1.5l-2.607-1.5Z"
}

public enum SVGPathParser {
    public static func parse(_ d: String) -> CGPath {
        var scanner = Scanner(d)
        let path = CGMutablePath()
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var activeCommand: Character?

        while true {
            scanner.skipSeparators()
            guard let peek = scanner.peek() else { break }

            if peek.isSVGCommand {
                activeCommand = scanner.advance()
            } else if activeCommand == nil {
                break
            }

            guard let cmd = activeCommand else { break }

            switch cmd {
            case "M", "m":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else {
                    return path
                }
                let pt = cmd == "m"
                    ? CGPoint(x: current.x + x, y: current.y + y)
                    : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                subpathStart = pt
                // SVG spec: subsequent coordinate pairs after M/m are treated as L/l.
                activeCommand = (cmd == "m") ? "l" : "L"

            case "L", "l":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else {
                    return path
                }
                let pt = cmd == "l"
                    ? CGPoint(x: current.x + x, y: current.y + y)
                    : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                current = pt

            case "H", "h":
                guard let x = scanner.nextNumber() else { return path }
                let nextX = (cmd == "h") ? current.x + x : x
                let pt = CGPoint(x: nextX, y: current.y)
                path.addLine(to: pt)
                current = pt

            case "V", "v":
                guard let y = scanner.nextNumber() else { return path }
                let nextY = (cmd == "v") ? current.y + y : y
                let pt = CGPoint(x: current.x, y: nextY)
                path.addLine(to: pt)
                current = pt

            case "C", "c":
                guard let x1 = scanner.nextNumber(),
                      let y1 = scanner.nextNumber(),
                      let x2 = scanner.nextNumber(),
                      let y2 = scanner.nextNumber(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber() else {
                    return path
                }
                let isRelative = (cmd == "c")
                let cp1 = isRelative
                    ? CGPoint(x: current.x + x1, y: current.y + y1)
                    : CGPoint(x: x1, y: y1)
                let cp2 = isRelative
                    ? CGPoint(x: current.x + x2, y: current.y + y2)
                    : CGPoint(x: x2, y: y2)
                let end = isRelative
                    ? CGPoint(x: current.x + x, y: current.y + y)
                    : CGPoint(x: x, y: y)
                path.addCurve(to: end, control1: cp1, control2: cp2)
                current = end

            case "A", "a":
                guard let rx = scanner.nextNumber(),
                      let ry = scanner.nextNumber(),
                      let rotation = scanner.nextNumber(),
                      let largeArc = scanner.nextFlag(),
                      let sweep = scanner.nextFlag(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber() else {
                    return path
                }
                let end = (cmd == "a")
                    ? CGPoint(x: current.x + x, y: current.y + y)
                    : CGPoint(x: x, y: y)
                addSVGArc(
                    to: path,
                    from: current,
                    to: end,
                    rx: Double(rx),
                    ry: Double(ry),
                    xAxisRotationDegrees: Double(rotation),
                    largeArc: largeArc,
                    sweep: sweep
                )
                current = end

            case "Z", "z":
                path.closeSubpath()
                current = subpathStart
                activeCommand = nil

            default:
                return path
            }
        }

        return path
    }

    public static func parse(_ d: String, viewBox: CGFloat, into rect: CGRect) -> CGPath {
        guard viewBox > 0, !rect.isEmpty else {
            return CGMutablePath()
        }
        let base = parse(d)
        let scale = min(rect.width, rect.height) / viewBox
        let ox = rect.midX - (viewBox * 0.5) * scale
        let oy = rect.midY - (viewBox * 0.5) * scale
        var transform = CGAffineTransform(translationX: ox, y: oy).scaledBy(x: scale, y: scale)
        return base.copy(using: &transform) ?? base
    }

    /// Converts an SVG elliptical arc command into cubic Bezier segments using
    /// W3C SVG 1.1 Appendix F.6.5 / F.6.6 parameterization.
    private static func addSVGArc(
        to path: CGMutablePath,
        from start: CGPoint,
        to end: CGPoint,
        rx rawRx: Double,
        ry rawRy: Double,
        xAxisRotationDegrees: Double,
        largeArc: Bool,
        sweep: Bool
    ) {
        let x1 = Double(start.x)
        let y1 = Double(start.y)
        let x2 = Double(end.x)
        let y2 = Double(end.y)

        if x1 == x2 && y1 == y2 {
            return
        }

        var rx = abs(rawRx)
        var ry = abs(rawRy)
        if rx == 0 || ry == 0 {
            path.addLine(to: end)
            return
        }

        let phi = xAxisRotationDegrees * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (x1 - x2) * 0.5
        let dy2 = (y1 - y2) * 0.5
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let x1pSq = x1p * x1p
        let y1pSq = y1p * y1p
        var rxSq = rx * rx
        var rySq = ry * ry

        let lambda = x1pSq / rxSq + y1pSq / rySq
        if lambda > 1.0 {
            let scaleUp = sqrt(lambda)
            rx *= scaleUp
            ry *= scaleUp
            rxSq = rx * rx
            rySq = ry * ry
        }

        let denom = rxSq * y1pSq + rySq * x1pSq
        let num = max(0.0, rxSq * rySq - denom)
        let sign = (largeArc == sweep) ? -1.0 : 1.0
        let coef = denom > 0 ? sign * sqrt(num / denom) : 0.0

        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) * 0.5
        let cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) * 0.5

        let vx1 = (x1p - cxp) / rx
        let vy1 = (y1p - cyp) / ry
        let vx2 = (-x1p - cxp) / rx
        let vy2 = (-y1p - cyp) / ry

        let theta1 = vectorAngle(1.0, 0.0, vx1, vy1)
        var dTheta = vectorAngle(vx1, vy1, vx2, vy2)
        if !sweep && dTheta > 0 {
            dTheta -= 2.0 * .pi
        } else if sweep && dTheta < 0 {
            dTheta += 2.0 * .pi
        }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi * 0.5))))
        let delta = dTheta / Double(segments)
        let alpha = (4.0 / 3.0) * tan(delta * 0.25)

        for index in 0..<segments {
            let t1 = theta1 + Double(index) * delta
            let t2 = t1 + delta

            let cos1 = cos(t1)
            let sin1 = sin(t1)
            let cos2 = cos(t2)
            let sin2 = sin(t2)

            let c1x = cos1 - alpha * sin1
            let c1y = sin1 + alpha * cos1
            let c2x = cos2 + alpha * sin2
            let c2y = sin2 - alpha * cos2

            let mapPoint: (Double, Double) -> CGPoint = { u, v in
                CGPoint(
                    x: cx + cosPhi * (rx * u) - sinPhi * (ry * v),
                    y: cy + sinPhi * (rx * u) + cosPhi * (ry * v)
                )
            }

            let cp1 = mapPoint(c1x, c1y)
            let cp2 = mapPoint(c2x, c2y)
            let segEnd = (index == segments - 1) ? end : mapPoint(cos2, sin2)
            path.addCurve(to: segEnd, control1: cp1, control2: cp2)
        }
    }

    private static func vectorAngle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
        let dot = ux * vx + uy * vy
        let len = sqrt((ux * ux + uy * uy) * (vx * vx + vy * vy))
        guard len > 0 else { return 0 }
        let ratio = max(-1.0, min(1.0, dot / len))
        let sign = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
        return sign * acos(ratio)
    }
}

private struct Scanner {
    private let chars: [Character]
    private var index: Int = 0

    init(_ string: String) {
        self.chars = Array(string)
    }

    func peek() -> Character? {
        guard index < chars.count else { return nil }
        return chars[index]
    }

    @discardableResult
    mutating func advance() -> Character? {
        guard index < chars.count else { return nil }
        let ch = chars[index]
        index += 1
        return ch
    }

    mutating func skipSeparators() {
        while let ch = peek(), ch.isWhitespace || ch == "," {
            index += 1
        }
    }

    mutating func nextFlag() -> Bool? {
        skipSeparators()
        guard let ch = peek(), ch == "0" || ch == "1" else {
            return nil
        }
        index += 1
        return ch == "1"
    }

    mutating func nextNumber() -> CGFloat? {
        skipSeparators()
        let start = index
        var hasDigits = false
        var hasDot = false

        if let ch = peek(), ch == "+" || ch == "-" {
            index += 1
        }

        while let ch = peek() {
            if ch >= "0" && ch <= "9" {
                hasDigits = true
                index += 1
            } else if ch == "." && !hasDot {
                hasDot = true
                index += 1
            } else {
                break
            }
        }

        if hasDigits, let ch = peek(), ch == "e" || ch == "E" {
            let expStart = index
            index += 1
            if let sign = peek(), sign == "+" || sign == "-" {
                index += 1
            }
            var expDigits = false
            while let d = peek(), d >= "0" && d <= "9" {
                expDigits = true
                index += 1
            }
            if !expDigits {
                index = expStart
            }
        }

        guard hasDigits else {
            index = start
            return nil
        }

        guard let value = Double(String(chars[start..<index])) else {
            index = start
            return nil
        }
        return CGFloat(value)
    }
}

private extension Character {
    var isSVGCommand: Bool {
        switch self {
        case "M", "m", "L", "l", "H", "h", "V", "v", "C", "c", "A", "a", "Z", "z":
            return true
        default:
            return false
        }
    }
}
