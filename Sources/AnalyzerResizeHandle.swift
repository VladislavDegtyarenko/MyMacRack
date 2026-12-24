import SwiftUI

/** Move only the guide during a drag. Resizing the panel rebuilds the spectrum masks. */
struct AnalyzerResizeHandle: View {
    static let bottomInset: CGFloat = 8
    private static let hitHeight: CGFloat = 12

    let sizes: AnalyzerHeight
    @Binding var height: Int
    var limit: Int = .max
    @Environment(\.colorScheme) private var scheme
    @State private var preview: Int?
    @State private var hovered = false

    private var displayed: Int { min(height, limit) }

    var body: some View {
        ResizeArea(hovered: $hovered, onResize: resize, onReset: { height = sizes.normal })
            .frame(height: Self.hitHeight)
            .onDisappear { preview = nil }
            .overlay {
                if let preview {
                    ZStack(alignment: .trailing) {
                        Rectangle().fill(Color.accent(scheme)).frame(height: 1)
                        Text("\(preview) pt")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(scheme == .dark ? .black : .white)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.accent(scheme), in: Capsule())
                            .fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .offset(y: CGFloat(preview - displayed))
                    .allowsHitTesting(false)
                } else if hovered {
                    Capsule().fill(Color.accent(scheme))
                        .frame(width: 40, height: 2)
                        .allowsHitTesting(false)
                }
            }
            .offset(y: Self.hitHeight / 2)
            .padding(.horizontal, 8)
            .help("Drag to adjust \(sizes.title). Double-click to reset.")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(sizes.title)
            .accessibilityValue("\(displayed) pt")
            .accessibilityAdjustableAction { direction in
                height = min(limit, sizes.clamped(displayed + (direction == .increment ? 1 : -1)))
            }
            .accessibilityAction(named: "Reset height") { height = sizes.normal }
    }

    /** Commit only when the mouse is released, even if it leaves the panel. */
    private func resize(delta: Int, finished: Bool) {
        let proposed = min(limit, sizes.clamped(displayed + delta))
        preview = finished ? nil : proposed
        if finished && proposed != displayed {
            height = proposed
        }
    }

    /** Give the edge its own mouse target, separate from the meter's click-to-reset action. */
    private struct ResizeArea: NSViewRepresentable {
        @Binding var hovered: Bool
        let onResize: (Int, Bool) -> Void
        let onReset: () -> Void

        func makeNSView(context: Context) -> ResizeView {
            let view = ResizeView()
            // An unclipped hosting view can report the whole panel as its visible rect.
            view.clipsToBounds = true
            // Pinned panels can be inactive. AppKit only delivers cursorUpdate in the active app.
            view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                                                owner: view, userInfo: nil))
            view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInActiveApp, .cursorUpdate],
                                                owner: view, userInfo: nil))
            return view
        }

        func updateNSView(_ view: ResizeView, context: Context) {
            view.area = self
        }

        final class ResizeView: NSView {
            var area: ResizeArea?
            private var startY: CGFloat?

            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

            override func cursorUpdate(with event: NSEvent) {
                NSCursor.resizeUpDown.set()
            }

            override func mouseEntered(with event: NSEvent) {
                area?.hovered = true
                NSCursor.resizeUpDown.set()
            }

            override func mouseExited(with event: NSEvent) {
                area?.hovered = false
                if NSCursor.current == .resizeUpDown {
                    NSCursor.arrow.set()
                }
            }

            override func mouseDown(with event: NSEvent) {
                if event.clickCount == 2 {
                    startY = nil
                    area?.onReset()
                } else {
                    startY = event.locationInWindow.y
                }
            }

            override func mouseDragged(with event: NSEvent) {
                updateDrag(event, finished: false)
            }

            override func mouseUp(with event: NSEvent) {
                updateDrag(event, finished: true)
                startY = nil
            }

            /** AppKit window coordinates increase upward. */
            private func updateDrag(_ event: NSEvent, finished: Bool) {
                guard let startY else { return }
                area?.onResize(Int((startY - event.locationInWindow.y).rounded()), finished)
            }
        }
    }
}
