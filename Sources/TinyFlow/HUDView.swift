import SpeechEngine
import SwiftUI
import TinyFlowCore

struct HUDView: View {
    let controller: DictationController
    let copy: () -> Void

    var body: some View {
        if controller.state != .idle {
            content
                .padding(14)
                .frame(width: 460, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder private var content: some View {
        switch controller.state {
        case .idle:
            EmptyView()
        case .recording, .finalizing, .inserting:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    status
                    Spacer()
                    Text(controller.activeLanguage.displayName).foregroundStyle(.secondary)
                    Button("Cancel", action: controller.cancel).disabled(controller.state == .inserting)
                }
                if !controller.transcript.text.isEmpty { RecentLines(text: liveText) }
            }
        case .modelMissing(let bytes):
            VStack(alignment: .leading, spacing: 10) {
                Text("This language needs a speech model. It is downloaded once and runs on this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Spacer()
                    Button("Close", action: controller.close)
                    Button(HUDText.download(controller.language, bytes: bytes), action: controller.download)
                }
            }
        case .downloading(let fraction):
            HStack(spacing: 10) {
                ProgressView(value: fraction) { Text("Downloading speech model…") }
                Button("Cancel", action: controller.cancel)
            }
        case .holding(let reason):
            VStack(alignment: .leading, spacing: 8) {
                row(HUDText.message(reason)) {
                    if reason == .noAccessibility { Button("Open Settings", action: SystemSettings.openAccessibility) }
                    Button("Copy", action: copy)
                }
                RecentLines(text: AttributedString(controller.heldText ?? ""))
            }
        case .failed(let failure):
            row(HUDText.message(failure)) {
                if failure == .microphoneDenied { Button("Open Settings", action: SystemSettings.openMicrophone) }
                if failure == .downloadFailed { Button("Try Again", action: controller.download) }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if controller.state == .recording {
            Circle().fill(.red).frame(width: 9, height: 9)
            if let started = controller.recordingStarted {
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(Duration.seconds(max(0, context.date.timeIntervalSince(started).rounded())), format: .time(pattern: .minuteSecond))
                        .monospacedDigit()
                }
            }
            LevelBars(level: controller.level)
        } else {
            ProgressView().controlSize(.small)
            Text("Finishing…")
        }
    }

    private var liveText: AttributedString {
        // The tentative words are the end of the text. They are dimmed because they may still change.
        let text = controller.transcript.text
        let committed = controller.transcript.committed
        var tentative = AttributedString(text.dropFirst(committed.count))
        tentative.foregroundColor = .secondary
        return AttributedString(committed) + tentative
    }

    private func row(_ message: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            buttons()
            Button("Close", action: controller.close)
        }
    }
}

/// Up to a few lines. Longer text shows its end.
private struct RecentLines: View {
    let text: AttributedString

    var body: some View {
        CappedHeight(maximum: 72) {
            ScrollView {
                Text(text).font(.title3).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
        }
    }
}

/// As tall as its content, up to a maximum.
private struct CappedHeight: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? ideal.width, height: min(ideal.height, maximum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct LevelBars: View {
    let level: Float
    private static let shape: [CGFloat] = [0.5, 0.8, 1, 0.7, 0.45]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Self.shape.indices, id: \.self) { index in
                // Speech is usually quiet on a linear scale, so the square root makes it visible.
                let height = min(1, CGFloat(level).squareRoot() * 2.2) * Self.shape[index]
                Capsule().fill(.tint).frame(width: 3, height: 3 + 15 * height)
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
