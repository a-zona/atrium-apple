import SwiftUI

struct MessageBubble: View {
    let role: MessageRole
    let content: String
    /// Long-press actions supplied by the transcript. `onResend` is nil for
    /// assistant bubbles (only user turns can be re-sent).
    var onCopy: (() -> Void)? = nil
    var onResend: (() -> Void)? = nil

    var body: some View {
        HStack {
            if role == .user { Spacer(minLength: 40) }
            if onCopy != nil || onResend != nil {
                bubbleText.contextMenu {
                    if let onCopy {
                        Button(action: onCopy) { Label("Copy", systemImage: "doc.on.doc") }
                    }
                    if let onResend {
                        Button(action: onResend) { Label("Send again", systemImage: "arrow.up.circle") }
                    }
                }
            } else {
                bubbleText
            }
            if role == .assistant { Spacer(minLength: 40) }
        }
    }

    /// The bubble's styled text, factored out so the long-press menu is only
    /// attached when there is at least one action — the in-flight streaming
    /// bubble passes no closures and shouldn't offer an empty menu.
    private var bubbleText: some View {
        Text(content)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(role == .user ? Color.accentColor : Color(.systemGray5), in: BubbleShape(isUser: role == .user))
            .foregroundStyle(role == .user ? .white : .primary)
    }

    /// Formats a reply's persisted stats into a transcript caption
    /// ("3.2s · 14.2 tok/s · 46 tokens"), or nil when there's nothing to show
    /// (#23). Pure so it's unit-testable.
    static func statsCaption(generationSeconds: Double?, tokenCount: Int?) -> String? {
        guard let seconds = generationSeconds, seconds > 0,
              let tokens = tokenCount, tokens > 0 else { return nil }
        let rate = Double(tokens) / seconds
        return String(format: "%.1fs · %.1f tok/s · %d tokens", seconds, rate, tokens)
    }
}

/// Rounded bubble with the sender-side corner squared off.
struct BubbleShape: Shape {
    let isUser: Bool
    func path(in rect: CGRect) -> Path {
        let radius: CGFloat = 14
        let corner: CGFloat = 3
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + radius, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - (isUser ? corner : radius), y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + (isUser ? corner : radius)),
                          control: CGPoint(x: rect.maxX - (isUser ? 0 : radius), y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
                          control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + (isUser ? radius : corner), y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - (isUser ? radius : corner)),
                          control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.minY),
                          control: CGPoint(x: rect.minX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
