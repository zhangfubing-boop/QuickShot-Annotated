import AppKit

/// Tools offered by the post-capture editor. Single-key shortcuts follow
/// ShotMate / Flameshot / iShot: P / A / R / T.
enum AnnotationTool: String, CaseIterable {
    case pen
    case arrow
    case rectangle
    case text

    var title: String {
        switch self {
        case .pen: return "画笔"
        case .arrow: return "箭头"
        case .rectangle: return "框选"
        case .text: return "文字"
        }
    }

    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .text: return "textformat"
        }
    }

    var keyCharacter: String {
        switch self {
        case .pen: return "p"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .text: return "t"
        }
    }

    var hint: String {
        switch self {
        case .pen: return "按住左键沿轨迹涂鸦"
        case .arrow: return "按住定起点，拖拽定方向长度"
        case .rectangle: return "按住定起点，拖拽调整红框"
        case .text: return "点击放置文字，↩ 提交"
        }
    }

    static func tool(for character: String) -> AnnotationTool? {
        allCases.first { $0.keyCharacter == character.lowercased() }
    }
}

/// Coordinates are stored in the *canvas view* coordinate space:
/// origin top-left, y grows downward, unit = point.
/// The renderer maps them into image pixels via viewSize.
enum AnnotationShape {
    case rectangle(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)
    case pen(points: [CGPoint])
    /// `at` is the top-left corner of the text in shape space.
    case text(at: CGPoint, string: String, fontSize: CGFloat)
}

enum AnnotationStyle {
    /// iShot-like alert red, readable on both light and dark screenshots.
    static let red = NSColor(srgbRed: 0.94, green: 0.16, blue: 0.13, alpha: 1.0)
    static let halo = NSColor.white.withAlphaComponent(0.92)

    static let lineWidth: CGFloat = 4
    static let haloWidth: CGFloat = 7
    static let textFontSize: CGFloat = 20
}
