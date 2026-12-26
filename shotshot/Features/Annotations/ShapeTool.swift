import AppKit
import CoreGraphics
import SwiftUI

/// Line, ellipse and highlight annotations: drawn into the exported image (`draw`)
/// and previewed on the editor canvas (`drawPreview`).
enum ShapeTool {
    /// Opacity of the highlight fill, which is multiplied over the image like a marker pen.
    static let highlightOpacity: CGFloat = 0.4

    /// Whether `type` is one of the shapes this tool draws.
    static func handles(_ type: AnnotationType) -> Bool {
        type == .line || type == .ellipse || type == .highlight
    }

    static func draw(_ annotation: Annotation, in context: CGContext, imageSize: CGSize, scaleFactor: CGFloat = 1.0) {
        let start = CGPoint(x: annotation.startPoint.x * scaleFactor, y: imageSize.height - annotation.startPoint.y * scaleFactor)
        let end = CGPoint(x: annotation.endPoint.x * scaleFactor, y: imageSize.height - annotation.endPoint.y * scaleFactor)
        let lineWidth = annotation.lineWidth * scaleFactor
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))

        context.saveGState()
        defer { context.restoreGState() }

        switch annotation.type {
        case .line:
            guard hypot(end.x - start.x, end.y - start.y) > 2 else { return }
            let path = CGMutablePath()
            path.move(to: start)
            path.addLine(to: end)
            strokeWithOutline(path, color: annotation.color.cgColor, lineWidth: lineWidth, outline: 4 * scaleFactor, in: context)
        case .ellipse:
            guard rect.width > 2 && rect.height > 2 else { return }
            strokeWithOutline(CGPath(ellipseIn: rect, transform: nil), color: annotation.color.cgColor, lineWidth: lineWidth, outline: 4 * scaleFactor, in: context)
        case .highlight:
            guard rect.width > 2 && rect.height > 2 else { return }
            context.setBlendMode(.multiply)
            context.setFillColor(annotation.color.withAlphaComponent(highlightOpacity).cgColor)
            context.fill(rect)
        default:
            return
        }
    }

    private static func strokeWithOutline(_ path: CGPath, color: CGColor, lineWidth: CGFloat, outline: CGFloat, in context: CGContext) {
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(lineWidth + outline)
        context.addPath(path)
        context.strokePath()
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.addPath(path)
        context.strokePath()
    }

    /// Draws the shape on the editor canvas, in display coordinates.
    static func drawPreview(
        _ type: AnnotationType,
        from start: CGPoint,
        to end: CGPoint,
        color: NSColor,
        lineWidth: CGFloat,
        context: inout GraphicsContext
    ) {
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        let swiftUIColor = Color(nsColor: color)
        switch type {
        case .line:
            var path = Path()
            path.move(to: start)
            path.addLine(to: end)
            strokeWithOutline(path, color: swiftUIColor, lineWidth: lineWidth, context: &context)
        case .ellipse:
            strokeWithOutline(Path(ellipseIn: rect), color: swiftUIColor, lineWidth: lineWidth, context: &context)
        case .highlight:
            var layer = context
            layer.blendMode = .multiply
            layer.fill(Path(rect), with: .color(swiftUIColor.opacity(highlightOpacity)))
        default:
            return
        }
    }

    private static func strokeWithOutline(_ path: Path, color: Color, lineWidth: CGFloat, context: inout GraphicsContext) {
        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: lineWidth + 4, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }
}
