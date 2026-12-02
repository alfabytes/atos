import CoreGraphics
import Testing
@testable import TokenUsageCore

@Test func geminiSVGPathHasExact24x24BoundsAndFillGeometry() {
    let path = SVGPathParser.parse(BrandLogoSVG.geminiPathData)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(abs(box.minX - 0) < 0.05)
    #expect(abs(box.minY - 0) < 0.05)
    #expect(abs(box.width - 24) < 0.05)
    #expect(abs(box.height - 24) < 0.05)
    #expect(path.contains(CGPoint(x: 12, y: 12)))
    #expect(!path.contains(CGPoint(x: 1, y: 1)))
}

@Test func openAISVGPathHasValid24x24BoundsAndOpenHexagonalCenter() {
    let path = SVGPathParser.parse(BrandLogoSVG.openAIPathData)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(box.minX >= -0.5 && box.maxX <= 24.5)
    #expect(box.minY >= -0.5 && box.maxY <= 24.5)
    #expect(box.width > 20 && box.height > 22)
    // Interlocking outer blossom must be filled while the center hexagon remains hollow
    #expect(!path.contains(CGPoint(x: 12, y: 12), using: .evenOdd))
    #expect(!path.contains(CGPoint(x: 12, y: 12), using: .winding))
    #expect(path.contains(CGPoint(x: 12, y: 23.2), using: .winding))
}

@Test func svgParserHandlesCompactNumbersAndArcFlagsWithoutSpaces() {
    let compact = "M2.34 7.896a4.5 4.5 0 012.366-1.973v5.677a.08.08 0 01-.071 0z"
    let path = SVGPathParser.parse(compact)
    let box = path.boundingBoxOfPath
    #expect(!box.isEmpty)
    #expect(!box.minX.isNaN && !box.maxY.isNaN)
    #expect(box.width > 1.5 && box.height > 4.0)
}
