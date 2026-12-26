import AppKit
import CoreGraphics
import CoreText
import Foundation
import SwiftUI

/// Draws a numbered step marker: a filled circle with a white border and a white number.
struct StepMarkerTool: AnnotationToolProtocol {
    static func draw(_ annotation: Annotation, in context: CGContext, imageSize: CGSize, scaleFactor: CGFloat = 1.0) {
        guard let number = annotation.stepNumber else { return }

        let scale = scaleFactor
        let radius = Annotation.stepMarkerRadius(fontSize: annotation.fontSize) * scale
        // Annotation coordinates are top-left based; CGContext is bottom-left based.
        let center = CGPoint(
            x: annotation.endPoint.x * scale,
            y: imageSize.height - annotation.endPoint.y * scale
        )
        let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let borderWidth = max(2, radius * 0.12)

        context.saveGState()

        context.setFillColor(annotation.color.cgColor)
        context.fillEllipse(in: circle)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(borderWidth)
        context.strokeEllipse(in: circle.insetBy(dx: borderWidth / 2, dy: borderWidth / 2))

        let font = NSFont.systemFont(ofSize: Annotation.stepMarkerFontSize(radius: radius), weight: .bold)
        let string = NSAttributedString(string: "\(number)", attributes: [
            .font: font,
            .foregroundColor: NSColor.white
        ])
        let line = CTLineCreateWithAttributedString(string)
        let textBounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(
            x: center.x - textBounds.width / 2 - textBounds.minX,
            y: center.y - textBounds.height / 2 - textBounds.minY
        )
        CTLineDraw(line, context)

        context.restoreGState()
    }

    /// Draws the marker in the editor canvas (display coordinates, top-left origin).
    static func drawPreview(number: Int, at center: CGPoint, radius: CGFloat, color: NSColor, context: inout GraphicsContext) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let borderWidth = max(2, radius * 0.12)
        context.fill(Path(ellipseIn: rect), with: .color(Color(nsColor: color)))
        context.stroke(
            Path(ellipseIn: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2)),
            with: .color(.white),
            lineWidth: borderWidth
        )
        let label = Text(verbatim: "\(number)")
            .font(.system(size: Annotation.stepMarkerFontSize(radius: radius), weight: .bold))
            .foregroundColor(.white)
        context.draw(label, at: center, anchor: .center)
    }
}
