import Foundation

/// Pointer state is independent of cursor rendering and docking presentation.
/// A stationary hold never starts a pane drag; once active, it stays active
/// until release/cancel even if the pointer returns inside the threshold.
struct WorkspacePaneDragGesture {
    private var origin: CGPoint?
    private(set) var isDragging = false
    mutating func begin(at point:CGPoint) { origin = point; isDragging = false }
    mutating func move(to point:CGPoint) -> Bool {
        guard let origin else { return false }
        if hypot(point.x-origin.x,point.y-origin.y) >= 8 { isDragging = true }
        return isDragging
    }
    mutating func finish() -> Bool {
        let active = isDragging; origin = nil; isDragging = false; return active
    }
    mutating func cancel() { origin = nil; isDragging = false }
}
