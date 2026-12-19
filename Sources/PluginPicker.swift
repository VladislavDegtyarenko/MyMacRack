import SwiftUI

struct PluginPicker: View {
    @Bindable var rack: Rack
    let openEditor: (Effect) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var visible = false
    @State private var hovering = false
    @State private var search = ""
    @State private var format = "All"
    @FocusState private var searchFocused: Bool

    private var empty: Bool { rack.effects.isEmpty }
    private var accent: Color { Color.accent(scheme) }
    private var choices: [Plugin] {
        let catalog = rack.session == nil ? Plugin.allCases : rack.catalog
        return catalog.filter { plugin in
            (format == "All" || format == plugin.format) &&
            (search.isEmpty || (plugin.name + " " + plugin.vendor).localizedCaseInsensitiveContains(search))
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search effects or manufacturers", text: $search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let first = choices.first(where: { $0.restriction == nil }) {
                        choose(first)
                    }
                }
            if !search.isEmpty {
                IconButton(symbol: "xmark.circle.fill", label: "Clear search") {
                    search = ""
                    searchFocused = true
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(searchFocused ? accent : .clear)
                .allowsHitTesting(false)
        }
    }

    var body: some View {
        Button(action: present) {
            Group {
                if empty {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(accent.opacity(0.12), in: Circle())
                            .foregroundStyle(accent)
                        Text("No effects").font(.headline)
                        Text("Click to add an effect").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Label("Add Effect", systemImage: "plus").fontWeight(.semibold)
                        .foregroundStyle(accent)
                        .frame(maxWidth: .infinity).frame(height: Layout.addHeight)
                        .overlay(alignment: .top) { Rectangle().fill(.primary.opacity(0.1)).frame(height: 1).padding(.horizontal, 12) }
                }
            }
            .background(accent.opacity(hovering ? 0.09 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Add Effect")
        .help("Add an effect to the chain")
        .disabled(rack.session != nil && (rack.hostFailed || rack.live.selected == nil))
        .popover(isPresented: $visible) {
            VStack(spacing: 10) {
                searchField
                Picker("Format", selection: $format) {
                    ForEach(["All", "AU", "CLAP", "VST3"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden()

                List(choices, id: \.self) { plugin in
                    Button { choose(plugin) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(plugin.name).lineLimit(1)
                                Text(plugin.vendor).font(.caption).foregroundStyle(.secondary)
                                if let reason = plugin.restriction {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(.yellow.opacity(0.8))
                                            .accessibilityHidden(true)
                                        Text(reason).fixedSize(horizontal: false, vertical: true)
                                    }
                                    .font(.caption)
                                }
                            }
                            Spacer()
                            Text(plugin.format).font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(plugin.restriction != nil)
                    .help(plugin.restriction ?? "Add and open \(plugin.rawValue)")
                }

                if rack.session != nil {
                    HStack {
                        if rack.scanning {
                            ProgressView().controlSize(.small)
                            Text("Scanning plug-ins…")
                        } else {
                            Text("\(rack.catalog.count) plug-ins · \(rack.skipped) skipped")
                        }
                        Spacer()
                        Button("Rescan") { rack.scan() }.disabled(rack.scanning)
                    }.font(.caption)
                }
            }.padding(14).frame(width: 336, height: 382)
        }
    }

    private func present() {
        search = ""
        visible = true
        if rack.session != nil && rack.catalog.isEmpty {
            rack.scan()
        }
    }

    private func choose(_ plugin: Plugin) {
        visible = false
        rack.add(plugin, openEditor: openEditor)
    }
}
