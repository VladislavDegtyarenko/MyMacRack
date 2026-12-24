import SwiftUI

struct EffectList: View {
    let rack: Rack
    let openEditor: (Effect) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragging = false
    @State private var preview: RowDrag?
    @State private var dragY: CGFloat = 0

    // Let the lifted row and its shadow use the panel margins without moving the controls.
    private let sideMargin: CGFloat = 16
    private let shadowRadius: CGFloat = 4

    private var slide: Animation? {
        reduceMotion ? nil : .smooth(duration: 0.16)
    }

    var body: some View {
        let effects = rack.effects
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        ForEach(Array(effects.enumerated()), id: \.element.id) { index, effect in
                            row(effect, at: index, count: effects.count)
                        }
                    }
                    .frame(height: CGFloat(effects.count) * Layout.rowHeight, alignment: .top)
                    PluginPicker(rack: rack, openEditor: openEditor).id("add")
                }
                .padding(.horizontal, sideMargin)
                .padding(.vertical, shadowRadius)
            }
            .padding(.horizontal, -sideMargin)
            .padding(.vertical, -shadowRadius)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: effects.count) { old, new in
                if new > old {
                    reader.scrollTo("add", anchor: .bottom)
                }
            }
        }
        .onChange(of: dragging) {
            if !dragging && preview != nil {
                withAnimation(slide) { preview = nil }
            }
        }
    }

    private func row(_ effect: Effect, at index: Int, count: Int) -> some View {
        let lifted = preview?.source == index
        let slot = preview?.slot(for: index) ?? index
        let restingY = CGFloat(slot) * Layout.rowHeight
        let surface = scheme == .dark ? Color(white: 0.16) : .white

        return HStack(spacing: 0) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 10))
                .foregroundStyle(lifted ? Color.accent(scheme) : Color.secondary)
                .frame(width: 28, height: Layout.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(reorder(effect.id, at: index, count: count))
                .help("Drag to reorder")
                .accessibilityLabel("Reorder \(effect.plugin.rawValue)")
                .accessibilityAction(named: "Move up") { rack.move(effect.id, by: -1) }
                .accessibilityAction(named: "Move down") { rack.move(effect.id, by: 1) }
            EffectRow(rack: rack, effect: effect) { openEditor(effect) }
        }
        .background {
            if lifted {
                RoundedRectangle(cornerRadius: 10)
                    .fill(surface)
                    .shadow(color: .black.opacity(0.20), radius: shadowRadius)
                    .padding(.horizontal, -sideMargin / 2)
                    .padding(.vertical, 2)
                    .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if !lifted && slot < count - 1 {
                Divider().padding(.leading, 74)
            }
        }
        .zIndex(lifted ? 1 : 0)
        .animation(slide, value: lifted)
        .geometryGroup()
        .modifier(RowOffset(y: lifted ? $dragY : .constant(restingY)))
        .animation(lifted ? nil : slide, value: slot)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -8)), removal: .identity))
    }

    /** Track the cursor in a stationary coordinate space and commit once on release. */
    private func reorder(_ id: UUID, at index: Int, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .updating($dragging) { _, flag, _ in flag = true }
            .onChanged { value in
                let drag = RowDrag(source: index, translation: value.translation.height,
                                   height: Layout.rowHeight, count: count)
                dragY = drag.position
                if preview?.source != index || preview?.destination != drag.destination {
                    preview = drag
                }
            }
            .onEnded { value in
                let final = RowDrag(source: index, translation: value.translation.height,
                                    height: Layout.rowHeight, count: count)
                withAnimation(slide) {
                    if final.destination != index {
                        rack.move(id, by: final.destination - index)
                    }

                    preview = nil
                }
            }
    }

    // Only the lifted row reads the cursor position between slot changes.
    private struct RowOffset: ViewModifier {
        @Binding var y: CGFloat

        func body(content: Content) -> some View {
            content.offset(y: y)
        }
    }
}
