import AppKit
import CoreGraphics

/// Draws annotations into the exported image.
enum AnnotationRenderer {
    /// Draws one annotation. `imageSize` is the context size in pixels; annotation
    /// coordinates are in points (top-left origin) and are multiplied by `scaleFactor`.
    static func draw(_ annotation: Annotation, in context: CGContext, imageSize: CGSize, scaleFactor: CGFloat) {
        switch annotation.type {
        case .arrow:
            ArrowTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        case .rectangle:
            RectangleTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        case .text:
            TextTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        case .mosaic:
            MosaicTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        case .stepMarker:
            StepMarkerTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        case .line, .ellipse, .highlight:
            ShapeTool.draw(annotation, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
        }
    }

    /// Renders `image` with `annotations` on a canvas of `canvasSize` points.
    ///
    /// The image is placed at `offset` (points, top-left origin); annotations are shifted by
    /// the same offset. When the canvas is larger than the image (annotations drawn outside
    /// it), the extra area is filled with white; otherwise the image's transparency is kept.
    static func render(
        _ image: CGImage,
        annotations: [Annotation],
        canvasSize: CGSize,
        offset: CGPoint,
        scaleFactor: CGFloat
    ) -> CGImage? {
        let pixelWidth = Int(canvasSize.width * scaleFactor)
        let pixelHeight = Int(canvasSize.height * scaleFactor)
        let isExpanded = offset != .zero || pixelWidth != image.width || pixelHeight != image.height
        let width = isExpanded ? pixelWidth : image.width
        let height = isExpanded ? pixelHeight : image.height

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        if isExpanded {
            context.setFillColor(CGColor.white)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }

        // CGContext has a bottom-left origin
        let imageX = offset.x * scaleFactor
        let imageY = CGFloat(height) - offset.y * scaleFactor - CGFloat(image.height)
        context.draw(image, in: CGRect(x: imageX, y: imageY, width: CGFloat(image.width), height: CGFloat(image.height)))

        let nsContext = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        let imageSize = CGSize(width: width, height: height)
        let imageRect = CGRect(x: imageX, y: imageY, width: CGFloat(image.width), height: CGFloat(image.height))
        for annotation in annotations {
            var shifted = annotation
            shifted.startPoint.x += offset.x
            shifted.startPoint.y += offset.y
            shifted.endPoint.x += offset.x
            shifted.endPoint.y += offset.y
            context.saveGState()
            if annotation.clipsToImage {
                context.clip(to: imageRect)
            }
            draw(shifted, in: context, imageSize: imageSize, scaleFactor: scaleFactor)
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()

        return context.makeImage()
    }
}
