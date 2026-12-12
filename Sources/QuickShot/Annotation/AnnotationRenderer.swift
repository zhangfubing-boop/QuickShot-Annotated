import AppKit
import CoreText
import ImageIO

/// Draws shapes into a CGContext whose coordinate system has a top-left origin
/// (y grows downward). Both the flipped NSView and the flipped bitmap context
/// satisfy this, so preview and final export are pixel-consistent.
enum AnnotationRenderer {

    static func imageSize(of pngData: Data) -> NSSize? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return NSSize(width: image.width, height: image.height)
    }

    /// Composites shapes onto the original PNG and returns a new PNG.
    /// - viewSize: canvas size in points (shapes live in this space)
    /// - strokeWidth: optional override in output pixels (used by the CLI demo)
    static func render(
        pngData: Data,
        shapes: [AnnotationShape],
        viewSize: NSSize,
        strokeWidth: CGFloat? = nil
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        let width = image.width
        let height = image.height
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.interpolationQuality = .high
        // A fresh CGBitmapContext is y-up; drawing a CGImage directly into it
        // already produces the correct orientation. Do NOT flip here.
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        let scaleX = CGFloat(width) / max(viewSize.width, 1)
        let scaleY = CGFloat(height) / max(viewSize.height, 1)
        let lineWidth = strokeWidth ?? (AnnotationStyle.lineWidth * scaleX)
        let haloWidth = strokeWidth.map { $0 * 1.75 } ?? (AnnotationStyle.haloWidth * scaleX)

        // Shapes use a top-left origin (same as the on-screen canvas).
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.scaleBy(x: scaleX, y: scaleY)
        for shape in shapes {
            draw(shape, in: context, lineWidth: lineWidth / scaleX, haloWidth: haloWidth / scaleX)
        }
        context.restoreGState()

        guard let output = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: output).representation(using: .png, properties: [:])
    }

    /// Shared drawing routine. `lineWidth` is expressed in the current
    /// (shape) coordinate space.
    static func draw(
        _ shape: AnnotationShape,
        in context: CGContext,
        lineWidth: CGFloat = AnnotationStyle.lineWidth,
        haloWidth: CGFloat = AnnotationStyle.haloWidth
    ) {
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch shape {
        case .rectangle(let from, let to):
            let rect = CGRect(
                x: min(from.x, to.x),
                y: min(from.y, to.y),
                width: abs(to.x - from.x),
                height: abs(to.y - from.y)
            )
            context.setStrokeColor(AnnotationStyle.halo.cgColor)
            context.setLineWidth(haloWidth)
            context.stroke(rect)
            context.setStrokeColor(AnnotationStyle.red.cgColor)
            context.setLineWidth(lineWidth)
            context.stroke(rect)

        case .arrow(let from, let to):
            let angle = atan2(to.y - from.y, to.x - from.x)
            let headLength = lineWidth * 4.2
            let headAngle: CGFloat = 0.46
            let wing1 = CGPoint(
                x: to.x - headLength * cos(angle - headAngle),
                y: to.y - headLength * sin(angle - headAngle)
            )
            let wing2 = CGPoint(
                x: to.x - headLength * cos(angle + headAngle),
                y: to.y - headLength * sin(angle + headAngle)
            )
            // Shorten the shaft so it meets the arrowhead cleanly.
            let shaftEnd = CGPoint(
                x: to.x - headLength * 0.72 * cos(angle),
                y: to.y - headLength * 0.72 * sin(angle)
            )

            let shaft = CGMutablePath()
            shaft.move(to: from)
            shaft.addLine(to: shaftEnd)

            let head = CGMutablePath()
            head.move(to: to)
            head.addLine(to: wing1)
            head.addLine(to: wing2)
            head.closeSubpath()

            context.setStrokeColor(AnnotationStyle.halo.cgColor)
            context.setLineWidth(haloWidth)
            context.addPath(shaft)
            context.strokePath()
            context.setFillColor(AnnotationStyle.halo.cgColor)
            context.addPath(head)
            context.fillPath()
            context.addPath(head)
            context.strokePath()

            context.setStrokeColor(AnnotationStyle.red.cgColor)
            context.setLineWidth(lineWidth)
            context.addPath(shaft)
            context.strokePath()
            context.setFillColor(AnnotationStyle.red.cgColor)
            context.addPath(head)
            context.fillPath()

        case .pen(let points):
            guard points.count > 1 else { break }
            let path = CGMutablePath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.addLine(to: point) }
            context.setStrokeColor(AnnotationStyle.halo.cgColor)
            context.setLineWidth(haloWidth)
            context.addPath(path)
            context.strokePath()
            context.setStrokeColor(AnnotationStyle.red.cgColor)
            context.setLineWidth(lineWidth)
            context.addPath(path)
            context.strokePath()

        case .text(let at, let string, let fontSize):
            guard !string.isEmpty else { break }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: fontSize),
                .foregroundColor: AnnotationStyle.red,
                .strokeColor: AnnotationStyle.halo,
                .strokeWidth: -3.0
            ]
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: string, attributes: attributes)
            )
            // The surrounding context is y-down. Flip locally so the glyphs
            // stay upright and the baseline sits just below `at`.
            context.saveGState()
            context.translateBy(x: at.x, y: at.y)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = CGPoint(x: 0, y: -fontSize * 0.82)
            CTLineDraw(line, context)
            context.restoreGState()
        }

        context.restoreGState()
    }
}
