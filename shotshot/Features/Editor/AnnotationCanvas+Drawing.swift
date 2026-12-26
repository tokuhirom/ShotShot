import AppKit
import SwiftUI

/// Drawing of annotations, the selection indicator and the crop overlay on the editor canvas.
extension AnnotationCanvas {
    func drawAnnotation(_ annotation: Annotation, context: inout GraphicsContext, scale: CGSize) {
        let displayStart = CGPoint(
            x: (annotation.startPoint.x + imageOffset.x) / scale.width,
            y: (annotation.startPoint.y + imageOffset.y) / scale.height
        )
        let displayEnd = CGPoint(
            x: (annotation.endPoint.x + imageOffset.x) / scale.width,
            y: (annotation.endPoint.y + imageOffset.y) / scale.height
        )

        switch annotation.type {
        case .arrow:
            drawArrow(from: displayStart, to: displayEnd, color: annotation.color, lineWidth: annotation.lineWidth, context: &context)
        case .rectangle:
            drawRectangle(from: displayStart, to: displayEnd, color: annotation.color, lineWidth: annotation.lineWidth, cornerRadius: annotation.cornerRadius, context: &context)
        case .text:
            if let text = annotation.text {
                // Scale font size to display scale
                let scaledFontSize = (annotation.fontSize ?? 16) / scale.height
                drawText(text, at: displayEnd, color: annotation.color, fontSize: scaledFontSize, context: &context)
            }
        case .mosaic:
            drawMosaicPreview(from: displayStart, to: displayEnd, context: &context)
        case .line, .ellipse, .highlight:
            ShapeTool.drawPreview(
                annotation.type, from: displayStart, to: displayEnd,
                color: annotation.color, lineWidth: annotation.lineWidth, context: &context
            )
        case .stepMarker:
            if let number = annotation.stepNumber {
                let radius = Annotation.stepMarkerRadius(fontSize: annotation.fontSize) / scale.height
                StepMarkerTool.drawPreview(number: number, at: displayEnd, radius: radius, color: annotation.color, context: &context)
            }
        }
    }

    func drawArrow(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat, context: inout GraphicsContext) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let length = hypot(end.x - start.x, end.y - start.y)

        guard length > 5 else { return }

        // Arrow dimensions
        let baseWidth = lineWidth * 0.15
        let headWidth = lineWidth * 3
        let headLength = lineWidth * 6

        // Calculate perpendicular direction
        let perpAngle = angle + .pi / 2

        // Shaft tapers from baseWidth at start to headWidth at head base
        let shaftLength = max(0, length - headLength)

        // Points for the tapered shaft
        let startLeft = CGPoint(
            x: start.x + baseWidth * cos(perpAngle),
            y: start.y + baseWidth * sin(perpAngle)
        )
        let startRight = CGPoint(
            x: start.x - baseWidth * cos(perpAngle),
            y: start.y - baseWidth * sin(perpAngle)
        )

        // Point where shaft meets head
        let shaftEnd = CGPoint(
            x: start.x + shaftLength * cos(angle),
            y: start.y + shaftLength * sin(angle)
        )
        let shaftEndLeft = CGPoint(
            x: shaftEnd.x + headWidth * 0.5 * cos(perpAngle),
            y: shaftEnd.y + headWidth * 0.5 * sin(perpAngle)
        )
        let shaftEndRight = CGPoint(
            x: shaftEnd.x - headWidth * 0.5 * cos(perpAngle),
            y: shaftEnd.y - headWidth * 0.5 * sin(perpAngle)
        )

        // Arrow head points
        let headLeft = CGPoint(
            x: shaftEnd.x + headWidth * cos(perpAngle),
            y: shaftEnd.y + headWidth * sin(perpAngle)
        )
        let headRight = CGPoint(
            x: shaftEnd.x - headWidth * cos(perpAngle),
            y: shaftEnd.y - headWidth * sin(perpAngle)
        )

        // Build arrow path
        var arrowPath = Path()
        arrowPath.move(to: startLeft)
        arrowPath.addLine(to: shaftEndLeft)
        arrowPath.addLine(to: headLeft)
        arrowPath.addLine(to: end)
        arrowPath.addLine(to: headRight)
        arrowPath.addLine(to: shaftEndRight)
        arrowPath.addLine(to: startRight)
        arrowPath.closeSubpath()

        // Draw outline
        context.stroke(arrowPath, with: .color(.white), lineWidth: lineWidth * 0.8)

        // Fill arrow
        context.fill(arrowPath, with: .color(Color(nsColor: color)))
    }

    func drawText(_ text: String, at point: CGPoint, color: NSColor, fontSize: CGFloat, context: inout GraphicsContext) {
        // White outline
        let strokeWidth: CGFloat = fontSize * 0.08
        let offsets: [(CGFloat, CGFloat)] = [
            (-strokeWidth, -strokeWidth), (0, -strokeWidth), (strokeWidth, -strokeWidth),
            (-strokeWidth, 0), (strokeWidth, 0),
            (-strokeWidth, strokeWidth), (0, strokeWidth), (strokeWidth, strokeWidth)
        ]

        for offset in offsets {
            let outlineText = Text(text)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundColor(.white)
            context.draw(outlineText, at: CGPoint(x: point.x + offset.0, y: point.y + offset.1), anchor: .topLeading)
        }

        // Main text
        let mainText = Text(text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(Color(nsColor: color))
        context.draw(mainText, at: point, anchor: .topLeading)
    }

    func drawRectangle(from start: CGPoint, to end: CGPoint, color: NSColor, lineWidth: CGFloat, cornerRadius: CGFloat?, context: inout GraphicsContext) {
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )

        guard rect.width > 2 && rect.height > 2 else { return }

        let path: Path
        if let radius = cornerRadius, radius > 0 {
            path = Path(roundedRect: rect, cornerRadius: radius)
        } else {
            path = Path(rect)
        }

        // Draw white outline
        context.stroke(path, with: .color(.white), lineWidth: lineWidth + 4)

        // Draw colored rectangle
        context.stroke(path, with: .color(Color(nsColor: color)), lineWidth: lineWidth)
    }

    func drawMosaicPreview(from start: CGPoint, to end: CGPoint, context: inout GraphicsContext) {
        let rect = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )

        let path = Path(rect)
        context.stroke(path, with: .color(.gray), style: StrokeStyle(lineWidth: 2, dash: [5, 5]))
    }

    func drawSelectionIndicator(for annotation: Annotation, context: inout GraphicsContext, scale: CGSize) {
        let displayStart = CGPoint(
            x: (annotation.startPoint.x + imageOffset.x) / scale.width,
            y: (annotation.startPoint.y + imageOffset.y) / scale.height
        )
        let displayEnd = CGPoint(
            x: (annotation.endPoint.x + imageOffset.x) / scale.width,
            y: (annotation.endPoint.y + imageOffset.y) / scale.height
        )

        let selectionRect: CGRect
        switch annotation.type {
        case .stepMarker:
            let radius = Annotation.stepMarkerRadius(fontSize: annotation.fontSize) / scale.height
            selectionRect = CGRect(x: displayEnd.x - radius - 4, y: displayEnd.y - radius - 4, width: radius * 2 + 8, height: radius * 2 + 8)
        case .arrow, .line:
            // For arrows and lines, use a rectangle that includes start and end points
            selectionRect = CGRect(
                x: min(displayStart.x, displayEnd.x) - 8,
                y: min(displayStart.y, displayEnd.y) - 8,
                width: abs(displayEnd.x - displayStart.x) + 16,
                height: abs(displayEnd.y - displayStart.y) + 16
            )
        case .rectangle, .mosaic, .ellipse, .highlight:
            selectionRect = CGRect(
                x: min(displayStart.x, displayEnd.x) - 4,
                y: min(displayStart.y, displayEnd.y) - 4,
                width: abs(displayEnd.x - displayStart.x) + 8,
                height: abs(displayEnd.y - displayStart.y) + 8
            )
        case .text:
            // Text is drawn at display scale, so scale bounds as well
            if let bounds = annotation.textBounds() {
                selectionRect = CGRect(
                    x: displayEnd.x - 4,
                    y: displayEnd.y - 4,
                    width: bounds.width / scale.width + 8,
                    height: bounds.height / scale.height + 8
                )
            } else {
                selectionRect = CGRect(x: displayEnd.x - 4, y: displayEnd.y - 4, width: 28, height: 28)
            }
        }

        let path = Path(selectionRect)
        context.stroke(path, with: .color(.blue), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))

        // Draw handles
        let handleSize: CGFloat = 8
        let handles: [CGPoint]

        if annotation.type == .stepMarker {
            // Step markers can only be moved, not resized
            handles = []
        } else if annotation.type == .arrow || annotation.type == .line {
            // For arrows and lines, only startPoint and endPoint
            handles = [displayStart, displayEnd]
        } else {
            // For rectangle/mosaic/text, use all four corners
            handles = [
                displayStart,
                displayEnd,
                CGPoint(x: displayStart.x, y: displayEnd.y),
                CGPoint(x: displayEnd.x, y: displayStart.y)
            ]
        }

        for handle in handles {
            let handleRect = CGRect(
                x: handle.x - handleSize / 2,
                y: handle.y - handleSize / 2,
                width: handleSize,
                height: handleSize
            )
            context.fill(Path(handleRect), with: .color(.white))
            context.stroke(Path(handleRect), with: .color(.blue), lineWidth: 1)
        }
    }

    func drawCropOverlay(cropRect: CGRect, context: inout GraphicsContext, scale: CGSize, canvasSize: CGSize) {
        // Convert from image coordinates to canvas coordinates (add imageOffset)
        let displayRect = CGRect(
            x: (cropRect.origin.x + imageOffset.x) / scale.width,
            y: (cropRect.origin.y + imageOffset.y) / scale.height,
            width: cropRect.width / scale.width,
            height: cropRect.height / scale.height
        )

        // Overlay that dims the outside area
        let dimColor = Color.black.opacity(0.5)

        // Top
        if displayRect.minY > 0 {
            let topRect = CGRect(x: 0, y: 0, width: canvasSize.width, height: displayRect.minY)
            context.fill(Path(topRect), with: .color(dimColor))
        }

        // Bottom
        if displayRect.maxY < canvasSize.height {
            let bottomRect = CGRect(x: 0, y: displayRect.maxY, width: canvasSize.width, height: canvasSize.height - displayRect.maxY)
            context.fill(Path(bottomRect), with: .color(dimColor))
        }

        // Left
        if displayRect.minX > 0 {
            let leftRect = CGRect(x: 0, y: displayRect.minY, width: displayRect.minX, height: displayRect.height)
            context.fill(Path(leftRect), with: .color(dimColor))
        }

        // Right
        if displayRect.maxX < canvasSize.width {
            let rightRect = CGRect(x: displayRect.maxX, y: displayRect.minY, width: canvasSize.width - displayRect.maxX, height: displayRect.height)
            context.fill(Path(rightRect), with: .color(dimColor))
        }

        // Crop area border
        let borderPath = Path(displayRect)
        context.stroke(borderPath, with: .color(.white), lineWidth: 2)

        // Corner handles
        let handleSize: CGFloat = 10
        let corners = [
            CGPoint(x: displayRect.minX, y: displayRect.minY),
            CGPoint(x: displayRect.maxX, y: displayRect.minY),
            CGPoint(x: displayRect.minX, y: displayRect.maxY),
            CGPoint(x: displayRect.maxX, y: displayRect.maxY)
        ]

        for corner in corners {
            let handleRect = CGRect(
                x: corner.x - handleSize / 2,
                y: corner.y - handleSize / 2,
                width: handleSize,
                height: handleSize
            )
            context.fill(Path(handleRect), with: .color(.white))
            context.stroke(Path(handleRect), with: .color(.accentColor), lineWidth: 2)
        }
    }
}
