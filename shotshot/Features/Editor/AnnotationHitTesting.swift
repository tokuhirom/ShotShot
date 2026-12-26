import CoreGraphics
import Foundation

extension Annotation {
    /// Whether a click at `point` (image coordinates) selects this annotation.
    /// Lines and arrows are hit near their segment, step markers inside their circle,
    /// text inside its bounds, and the other shapes inside their rectangle (plus a margin).
    func contains(_ point: CGPoint) -> Bool {
        switch type {
        case .arrow, .line:
            return segmentContains(point)
        case .rectangle, .mosaic, .ellipse, .highlight:
            return rectangleContains(point)
        case .text:
            return textContains(point)
        case .stepMarker:
            let radius = Self.stepMarkerRadius(fontSize: fontSize)
            return hypot(point.x - endPoint.x, point.y - endPoint.y) <= radius + 5
        }
    }

    private func segmentContains(_ point: CGPoint) -> Bool {
        let tolerance: CGFloat = 15.0
        let lineLength = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        guard lineLength > 0 else { return false }

        // Distance between the point and the segment
        let projection = ((point.x - startPoint.x) * (endPoint.x - startPoint.x)
            + (point.y - startPoint.y) * (endPoint.y - startPoint.y)) / (lineLength * lineLength)
        let t = max(0, min(1, projection))
        let nearest = CGPoint(x: startPoint.x + t * (endPoint.x - startPoint.x), y: startPoint.y + t * (endPoint.y - startPoint.y))
        return hypot(point.x - nearest.x, point.y - nearest.y) <= tolerance
    }

    private func rectangleContains(_ point: CGPoint) -> Bool {
        let rect = CGRect(
            x: min(startPoint.x, endPoint.x),
            y: min(startPoint.y, endPoint.y),
            width: abs(endPoint.x - startPoint.x),
            height: abs(endPoint.y - startPoint.y)
        )
        // Include the area near the border
        return rect.insetBy(dx: -10, dy: -10).contains(point)
    }

    private func textContains(_ point: CGPoint) -> Bool {
        guard let bounds = textBounds() else { return false }
        return bounds.insetBy(dx: -15, dy: -15).contains(point)
    }
}
