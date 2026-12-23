import SwiftUI
import TheaFigure

let ink = Color(red: 0.07, green: 0.07, blue: 0.11)
/// The app wears her colour. Views that watch the model or `Appearance` follow it at once.
@MainActor var accent: Color { Color(rgb: Appearance.shared.look.accent) }
@MainActor var pale: Color { Color(rgb: Appearance.shared.look.pale) }

/// How loudly Thea is speaking right now, 0...1. Separate from AppModel so it can change often.
@MainActor public final class SpeechLevel: ObservableObject { @Published public internal(set) var value: Float = 0 }

/// Thea herself, moving with her mood and voice.
public struct TheaView: View {
    private final class Motion { var animator = Animator() }
    let mood: Mood
    @ObservedObject var speech: SpeechLevel
    init(mood: Mood, speech: SpeechLevel) { self.mood = mood; self.speech = speech }
    @State private var motion = Motion()
    @ObservedObject private var appearance = Appearance.shared
    /// She moves even when the system asks for reduced motion, so this has its own switch.
    @AppStorage("animate") private var animate = true
    private var still: Bool { !animate }
    @Environment(\.displayScale) private var display
    /// A phone's third pixel is not worth a bigger picture 30 times a second.
    private var scale: CGFloat { min(2, display) }
    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let pose = still ? Pose.still(mood) : motion.animator.step(mood, level: Double(speech.value), time: context.date.timeIntervalSinceReferenceDate)
            Canvas { canvas, size in
                if let picture = Figure.image(pose, width: Int(size.width * scale), height: Int(size.height * scale), look: appearance.look) { canvas.draw(Image(decorative: picture, scale: scale), in: CGRect(origin: .zero, size: size)) }
            }
        }
    }
}

struct CallButton: View {
    let title: String, symbol: String
    var active = false, tint = pale
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 42, height: 34)
                    .background(active ? tint.opacity(0.28) : .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? tint : .white.opacity(0.08)))
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.buttonStyle(.plain).foregroundStyle(active ? .white : tint).opacity(enabled ? 1 : 0.35).accessibilityLabel(title)
    }
}
