import Foundation

/// One pointer step, already converted to shape space (top-left origin, points).
enum AnnotationGestureEvent {
    case down(NSPoint)
    case move(NSPoint)
    case up(NSPoint)
}

/// Pure state machine for the annotation pointer. Shared by AnnotationCanvas
/// (real NSEvents) and the headless self-test, so all three drag interactions
/// can be verified without posting synthetic mouse events.
///
/// Invariants:
/// - A gesture exists only between `down` and `up`; stray `move`/`up` are ignored.
/// - The tool is pinned at `down` for the whole gesture. Switching tools
///   mid-drag discards the in-flight stroke instead of retargeting it.
/// - `text` never enters a drag: it is handled by the canvas inline editor.
struct AnnotationGesture {

    static let minimumDrag: CGFloat = 6
    static let minimumArrowLength: CGFloat = 8
    static let penPointSpacing: CGFloat = 2

    private enum Phase {
        case idle
        case drawing(tool: AnnotationTool, start: NSPoint, current: NSPoint, points: [NSPoint])
    }

    private(set) var tool: AnnotationTool
    private var phase: Phase = .idle

    init(tool: AnnotationTool = .arrow) {
        self.tool = tool
    }

    var isDrawing: Bool {
        if case .drawing = phase { return true }
        return false
    }

    /// Live shape shown while the pointer is down (real-time preview).
    var preview: AnnotationShape? {
        guard case .drawing(let t, let start, let current, let points) = phase else { return nil }
        switch t {
        case .rectangle:
            return .rectangle(from: start, to: current)
        case .arrow:
            guard Self.distance(start, current) >= Self.minimumArrowLength else { return nil }
            return .arrow(from: start, to: current)
        case .pen:
            guard points.count > 1 else { return nil }
            return .pen(points: points)
        case .text:
            return nil
        }
    }

    /// Returns true when the tool actually changed.
    @discardableResult
    mutating func setTool(_ newTool: AnnotationTool) -> Bool {
        cancel() // never carry an in-flight stroke into another tool
        guard newTool != tool else { return false }
        tool = newTool
        return true
    }

    /// Drop the current stroke without committing anything.
    mutating func cancel() {
        phase = .idle
    }

    /// - Returns: the finished shape on a valid `up`, otherwise nil.
    mutating func handle(_ event: AnnotationGestureEvent) -> AnnotationShape? {
        switch event {
        case .down(let point):
            guard tool != .text else { return nil }
            phase = .drawing(tool: tool, start: point, current: point, points: [point])
            return nil

        case .move(let point):
            guard case .drawing(let t, let start, _, var points) = phase else { return nil }
            if t == .pen, let last = points.last,
               Self.distance(last, point) >= Self.penPointSpacing {
                points.append(point)
            }
            phase = .drawing(tool: t, start: start, current: point, points: points)
            return nil

        case .up(let point):
            guard case .drawing(let t, let start, _, var points) = phase else { return nil }
            phase = .idle
            switch t {
            case .rectangle:
                guard abs(point.x - start.x) >= Self.minimumDrag,
                      abs(point.y - start.y) >= Self.minimumDrag else { return nil }
                return .rectangle(from: start, to: point)
            case .arrow:
                guard Self.distance(start, point) >= Self.minimumArrowLength else { return nil }
                return .arrow(from: start, to: point)
            case .pen:
                if let last = points.last,
                   Self.distance(last, point) >= Self.penPointSpacing {
                    points.append(point)
                }
                guard points.count > 1 else { return nil }
                return .pen(points: points)
            case .text:
                return nil
            }
        }
    }

    private static func distance(_ a: NSPoint, _ b: NSPoint) -> CGFloat {
        hypot(b.x - a.x, b.y - a.y)
    }
}
