import Foundation

/// Undo and redo stacks of editor states, with a cap on how many undo states are kept.
struct UndoHistory<State> {
    let capacity: Int
    private(set) var undoStates: [State] = []
    private(set) var redoStates: [State] = []

    init(capacity: Int) {
        self.capacity = capacity
    }

    var canUndo: Bool { !undoStates.isEmpty }
    var canRedo: Bool { !redoStates.isEmpty }

    /// Records the state before a change. A new change discards the redo history.
    mutating func record(_ state: State) {
        push(state)
        redoStates.removeAll()
    }

    /// Returns the state to go back to, remembering `current` for redo.
    mutating func undo(from current: State) -> State? {
        guard let previous = undoStates.popLast() else { return nil }
        redoStates.append(current)
        return previous
    }

    /// Returns the state to go forward to, remembering `current` for undo.
    mutating func redo(from current: State) -> State? {
        guard let next = redoStates.popLast() else { return nil }
        push(current)
        return next
    }

    private mutating func push(_ state: State) {
        undoStates.append(state)
        if undoStates.count > capacity {
            undoStates.removeFirst(undoStates.count - capacity)
        }
    }
}
