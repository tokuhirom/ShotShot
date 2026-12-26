import AppKit
import SwiftUI

enum ResizeHandle {
    case startPoint      // Move startPoint
    case endPoint        // Move endPoint
    case startXEndY      // Move startPoint.x and endPoint.y (rectangle)
    case endXStartY      // Move endPoint.x and startPoint.y (rectangle)
}

struct AnnotationCanvas: View {
    @Bindable var viewModel: EditorViewModel
    let canvasSize: CGSize
    let expandedSize: CGSize
    let imageOffset: CGPoint
    @State private var isEditing = false
    @State private var editingText = ""  // Committed text
    @State private var displayText = ""  // Display text (updated during IME input)
    @State private var editingPosition: CGPoint = .zero  // Display coordinates
    @State private var editingImagePosition: CGPoint = .zero  // Image coordinates (fixed for expansion)
    @State private var editingAnnotationId: UUID?  // Editing text annotation ID (nil for new)
    @State private var isDraggingAnnotation = false
    @State private var isResizingAnnotation = false
    @State private var activeResizeHandle: ResizeHandle?
    @State private var dragStartPoint: CGPoint = .zero
    @State private var lastClickTime: Date = .distantPast
    @State private var lastClickPoint: CGPoint = .zero
    @State private var pendingSelectAnnotationId: UUID?  // Click selection for drawing tools
    @FocusState private var isTextFieldFocused: Bool

    var body: some View {
        ZStack {
            Canvas { context, size in
                let scale = CGSize(
                    width: expandedSize.width / canvasSize.width,
                    height: expandedSize.height / canvasSize.height
                )

                for annotation in viewModel.annotations {
                    // Mosaic is already applied in compositeImage, so skip
                    if annotation.type != .mosaic {
                        drawAnnotation(annotation, context: &context, scale: scale)
                    }

                    // Draw frame for selected annotation
                    if annotation.id == viewModel.selectedAnnotationId {
                        drawSelectionIndicator(for: annotation, context: &context, scale: scale)
                    }
                }

                if let current = viewModel.getCurrentAnnotation() {
                    drawAnnotation(current, context: &context, scale: scale)
                }

                // Draw the crop overlay
                if let cropRect = viewModel.cropRect {
                    drawCropOverlay(cropRect: cropRect, context: &context, scale: scale, canvasSize: size)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        handleDrag(value)
                    }
                    .onEnded { value in
                        handleDragEnd(value)
                    }
            )

            if isEditing {
                // Calculate display scale
                let displayScale = canvasSize.height / expandedSize.height
                let scaledFontSize = viewModel.fontSize * displayScale
                // Dynamic display position from image coordinates (tracks expansion)
                let scale = CGSize(
                    width: expandedSize.width / canvasSize.width,
                    height: expandedSize.height / canvasSize.height
                )
                let dynamicEditingPos = CGPoint(
                    x: (editingImagePosition.x + viewModel.imageOffset.x) / scale.width,
                    y: (editingImagePosition.y + viewModel.imageOffset.y) / scale.height
                )

                VStack {
                    HStack {
                        ZStack(alignment: .leading) {
                            // Outline text (white) - uses displayText
                            let strokeWidth: CGFloat = scaledFontSize * 0.08
                            let offsets: [(CGFloat, CGFloat)] = [
                                (-strokeWidth, -strokeWidth), (0, -strokeWidth), (strokeWidth, -strokeWidth),
                                (-strokeWidth, 0), (strokeWidth, 0),
                                (-strokeWidth, strokeWidth), (0, strokeWidth), (strokeWidth, strokeWidth)
                            ]
                            ForEach(0..<offsets.count, id: \.self) { i in
                                Text(displayText.isEmpty ? " " : displayText)
                                    .font(.system(size: scaledFontSize, weight: .bold))
                                    .foregroundColor(.white)
                                    .offset(x: offsets[i].0, y: offsets[i].1)
                            }

                            // IME-aware input field
                            IMEAwareTextField(
                                text: $editingText,
                                displayText: $displayText,
                                font: NSFont.boldSystemFont(ofSize: scaledFontSize),
                                textColor: viewModel.selectedColor,
                                onCommit: {
                                    finishTextEditing()
                                }
                            )
                            .frame(minWidth: 100, minHeight: scaledFontSize * 1.5)
                        }
                        .fixedSize()
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.black.opacity(0.3))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.accentColor, lineWidth: 2)
                        )
                        Spacer()
                    }
                    .padding(.leading, dynamicEditingPos.x)
                    .padding(.top, dynamicEditingPos.y)
                    Spacer()
                }
            }
        }
        .onChange(of: viewModel.selectedTool) { _, _ in
            // Commit IME when switching tools during text editing
            if isEditing {
                if let window = NSApp.keyWindow {
                    window.makeFirstResponder(nil)
                }
            }
        }
        .onChange(of: displayText) { _, newText in
            updateEditingTextBounds(text: newText)
        }
        .onChange(of: isEditing) { _, editing in
            if !editing {
                viewModel.editingTextBounds = nil
            }
        }
    }

    private func handleDrag(_ value: DragGesture.Value) {
        // End editing when clicking elsewhere during text input
        if isEditing {
            // Remove focus to commit pending IME text
            if let window = NSApp.keyWindow {
                window.makeFirstResponder(nil)
            }
            // finishTextEditing is called from controlTextDidEndEditing
            return
        }

        let scale = CGSize(
            width: expandedSize.width / canvasSize.width,
            height: expandedSize.height / canvasSize.height
        )

        let scaledStart = CGPoint(
            x: value.startLocation.x * scale.width - imageOffset.x,
            y: value.startLocation.y * scale.height - imageOffset.y
        )
        let scaledCurrent = CGPoint(
            x: value.location.x * scale.width - imageOffset.x,
            y: value.location.y * scale.height - imageOffset.y
        )

        // Drag start
        if viewModel.getCurrentAnnotation() == nil && !isDraggingAnnotation && !isResizingAnnotation {
            if viewModel.selectedTool == .select {
                // Detect double-click
                let now = Date()
                let clickInterval = now.timeIntervalSince(lastClickTime)
                let clickDistance = hypot(value.startLocation.x - lastClickPoint.x, value.startLocation.y - lastClickPoint.y)
                let isDoubleClick = clickInterval < 0.3 && clickDistance < 10

                lastClickTime = now
                lastClickPoint = value.startLocation

                // Select tool: select, move, resize
                if let selectedId = viewModel.selectedAnnotationId,
                   let annotation = viewModel.annotations.first(where: { $0.id == selectedId }),
                   let handle = hitTestResizeHandle(annotation: annotation, point: value.startLocation, scale: scale) {
                    // Hit resize handle -> resize mode
                    viewModel.saveStateForUndo()
                    isResizingAnnotation = true
                    activeResizeHandle = handle
                    dragStartPoint = scaledStart
                } else if let hitAnnotation = viewModel.hitTest(at: scaledStart) {
                    // Double-click text annotation -> edit mode
                    if isDoubleClick && hitAnnotation.type == .text {
                        startEditingTextAnnotation(hitAnnotation)
                        return
                    }
                    // Hit existing annotation -> select/move mode
                    viewModel.saveStateForUndo()
                    viewModel.selectAnnotation(id: hitAnnotation.id)
                    isDraggingAnnotation = true
                    dragStartPoint = scaledStart
                } else {
                    // No hit -> deselect
                    viewModel.deselectAnnotation()
                }
            } else if viewModel.selectedTool == .crop {
                // Crop tool: always start new crop selection
                viewModel.startCrop(at: scaledStart)
            } else if viewModel.selectedTool == .text {
                // Text tool: click to select existing or start new text
                if let hitAnnotation = viewModel.hitTest(at: scaledStart) {
                    pendingSelectAnnotationId = hitAnnotation.id
                } else {
                    viewModel.deselectAnnotation()
                }
            } else {
                // Drawing tools: click to select existing or create new
                if let hitAnnotation = viewModel.hitTest(at: scaledStart) {
                    // Existing annotation: click selects, drag creates new
                    pendingSelectAnnotationId = hitAnnotation.id
                } else {
                    viewModel.deselectAnnotation()
                    viewModel.startAnnotation(at: scaledStart)
                }
            }
        }

        // If dragging on an existing annotation, switch to creating new after a threshold
        if pendingSelectAnnotationId != nil {
            let dragDistance = hypot(value.location.x - value.startLocation.x, value.location.y - value.startLocation.y)
            if dragDistance > 5 {
                pendingSelectAnnotationId = nil
                viewModel.deselectAnnotation()
                // For the text tool, do not create a new annotation (handleDragEnd starts input)
                if viewModel.selectedTool != .text {
                    viewModel.startAnnotation(at: scaledStart)
                }
            }
        }

        // Dragging
        if isResizingAnnotation, let handle = activeResizeHandle {
            viewModel.resizeSelectedAnnotation(handle: handle, to: scaledCurrent)
        } else if isDraggingAnnotation {
            let delta = CGPoint(
                x: scaledCurrent.x - dragStartPoint.x,
                y: scaledCurrent.y - dragStartPoint.y
            )
            viewModel.moveSelectedAnnotation(by: delta)
            dragStartPoint = scaledCurrent
        } else if viewModel.selectedTool == .crop {
            // Update crop area
            viewModel.updateCrop(to: scaledCurrent)
        } else if viewModel.selectedTool != .text && viewModel.selectedTool != .select {
            viewModel.updateAnnotation(to: scaledCurrent)
        }
    }

    private func handleDragEnd(_ value: DragGesture.Value) {
        let scale = CGSize(
            width: expandedSize.width / canvasSize.width,
            height: expandedSize.height / canvasSize.height
        )

        let scaledEnd = CGPoint(
            x: value.location.x * scale.width - imageOffset.x,
            y: value.location.y * scale.height - imageOffset.y
        )

        if let annotationId = pendingSelectAnnotationId {
            // Click selects existing annotation
            pendingSelectAnnotationId = nil
            viewModel.selectAnnotation(id: annotationId)
            viewModel.selectedTool = .select
        } else if isResizingAnnotation {
            // Resize complete
            isResizingAnnotation = false
            activeResizeHandle = nil
        } else if isDraggingAnnotation {
            // Move complete
            isDraggingAnnotation = false
        } else if viewModel.selectedTool == .text {
            editingPosition = value.location
            // Keep image coordinates fixed (unaffected by expansion offset changes)
            editingImagePosition = scaledEnd
            isEditing = true
            // Set initial bounds (empty text)
            updateEditingTextBounds(text: "")
        } else {
            viewModel.finishAnnotation(at: scaledEnd)
        }
    }

    private func hitTestResizeHandle(annotation: Annotation, point: CGPoint, scale: CGSize) -> ResizeHandle? {
        let displayStart = CGPoint(
            x: (annotation.startPoint.x + imageOffset.x) / scale.width,
            y: (annotation.startPoint.y + imageOffset.y) / scale.height
        )
        let displayEnd = CGPoint(
            x: (annotation.endPoint.x + imageOffset.x) / scale.width,
            y: (annotation.endPoint.y + imageOffset.y) / scale.height
        )

        let handleSize: CGFloat = 16  // Larger size for hit testing

        // Step markers have no resize handles
        if annotation.type == .stepMarker {
            return nil
        }

        // For arrows and lines, only startPoint and endPoint
        if annotation.type == .arrow || annotation.type == .line {
            let handles: [(ResizeHandle, CGPoint)] = [
                (.startPoint, displayStart),
                (.endPoint, displayEnd)
            ]
            for (handle, handlePoint) in handles {
                let handleRect = CGRect(
                    x: handlePoint.x - handleSize / 2,
                    y: handlePoint.y - handleSize / 2,
                    width: handleSize,
                    height: handleSize
                )
                if handleRect.contains(point) {
                    return handle
                }
            }
        } else {
            // For rectangle/mosaic/text, use all four corners
            let handles: [(ResizeHandle, CGPoint)] = [
                (.startPoint, displayStart),
                (.endPoint, displayEnd),
                (.startXEndY, CGPoint(x: displayStart.x, y: displayEnd.y)),
                (.endXStartY, CGPoint(x: displayEnd.x, y: displayStart.y))
            ]
            for (handle, handlePoint) in handles {
                let handleRect = CGRect(
                    x: handlePoint.x - handleSize / 2,
                    y: handlePoint.y - handleSize / 2,
                    width: handleSize,
                    height: handleSize
                )
                if handleRect.contains(point) {
                    return handle
                }
            }
        }
        return nil
    }

    private func updateEditingTextBounds(text: String) {
        guard isEditing else { return }
        // editingImagePosition uses the fixed image coordinates from edit start
        // (unaffected by expansion-related imageOffset changes)
        viewModel.editingTextBounds = Annotation.computeTextBounds(
            text: text,
            fontSize: viewModel.fontSize,
            origin: editingImagePosition
        )
    }

    private func finishTextEditing() {
        // Use displayText (latest input)
        let finalText = displayText

        defer {
            isEditing = false
            editingText = ""
            displayText = ""
            editingAnnotationId = nil
        }

        guard !finalText.isEmpty else {
            // If empty, delete the previously edited annotation
            if let annotationId = editingAnnotationId {
                viewModel.deleteAnnotation(id: annotationId)
            }
            return
        }

        if let annotationId = editingAnnotationId {
            // Update existing annotation
            viewModel.updateTextAnnotation(id: annotationId, text: finalText)
        } else {
            // Create new (editingImagePosition is fixed at edit start)
            viewModel.addTextAnnotation(at: editingImagePosition, text: finalText)
        }
    }

    private func startEditingTextAnnotation(_ annotation: Annotation) {
        guard annotation.type == .text, let text = annotation.text else { return }

        let scale = CGSize(
            width: expandedSize.width / canvasSize.width,
            height: expandedSize.height / canvasSize.height
        )

        // Convert from image coordinates to canvas coordinates (add imageOffset)
        editingPosition = CGPoint(
            x: (annotation.endPoint.x + imageOffset.x) / scale.width,
            y: (annotation.endPoint.y + imageOffset.y) / scale.height
        )
        // Keep image coordinates fixed
        editingImagePosition = annotation.endPoint
        editingText = text
        displayText = text
        editingAnnotationId = annotation.id
        isEditing = true
        // Set bounds for the editing text
        updateEditingTextBounds(text: text)

        // Deselect while editing
        viewModel.deselectAnnotation()
    }
}
