import SwiftUI

struct PluginPicker: View {
    @Bindable var rack: Rack
    let openEditor: (Effect) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var hovering = false
    @State private var search = ""
    @State private var format = "All"
    @FocusState private var searchFocused: Bool
    @State private var isFavoritesOnly = false
    @AppStorage("plugin-grouping") private var grouping = PluginGrouping.none

    private var empty: Bool { rack.effects.isEmpty }
    private var accent: Color { Color.accent(scheme) }
    private var sections: [PluginGrouping.Section] {
        let catalog = rack.session == nil ? Plugin.allCases : rack.catalog
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = catalog.filter { plugin in
            (format == "All" || format == plugin.format) &&
            (!isFavoritesOnly || rack.favoritePluginIDs.contains(plugin.favoriteID)) &&
            (query.isEmpty || "\(plugin.name) \(plugin.vendor)".localizedCaseInsensitiveContains(query))
        }
        return grouping.sections(for: choices)
    }

    private func searchField(_ results: [PluginGrouping.Section]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search effects or manufacturers", text: $search)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let first = results.lazy.flatMap(\.plugins).first(where: { $0.restriction == nil }) {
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
                        .overlay(alignment: .top) { Color.primary.opacity(0.1).frame(height: 1) }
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
            let results = sections
            VStack(spacing: 10) {
                searchField(results)

                HStack(spacing: 8) {
                    Picker("Catalog", selection: $isFavoritesOnly) {
                        Text("All Effects").tag(false)
                        Text("Favorites").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("Group by", selection: $grouping) {
                        ForEach(PluginGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .help("Group effects by vendor or effect type")
                }

                Picker("Format", selection: $format) {
                    ForEach(["All", "AU", "CLAP", "VST3"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden()

                if results.isEmpty {
                    Text(emptyMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(results) { group in
                            if let title = group.title {
                                Section(title) { rows(group.plugins) }
                            } else {
                                rows(group.plugins)
                            }
                        }
                    }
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
            }.padding(14).frame(width: 356, height: 420)
        }
    }

    private var emptyMessage: String {
        if rack.scanning {
            return "Scanning plug-ins…"
        }

        if isFavoritesOnly && rack.favoritePluginIDs.isEmpty {
            return "Use the star next to an effect to add it to Favorites."
        }

        return "No matching effects"
    }

    private func rows(_ plugins: [Plugin]) -> some View {
        ForEach(plugins, id: \.self) { plugin in
            let isFavorite = rack.favoritePluginIDs.contains(plugin.favoriteID)
            let variant = "\(plugin.rawValue) (\(plugin.format))"
            let favoriteAction = isFavorite ? "Remove \(variant) from Favorites" : "Add \(variant) to Favorites"
            HStack(spacing: 8) {
                Button { choose(plugin) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(plugin.name).lineLimit(1)
                            if !plugin.vendor.isEmpty {
                                Text(plugin.vendor).font(.caption).foregroundStyle(.secondary)
                            }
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
                .accessibilityLabel("Add \(variant)")
                .help(plugin.restriction ?? "Add and open \(variant)")

                IconButton(
                    symbol: isFavorite ? "star.fill" : "star",
                    label: favoriteAction,
                    color: isFavorite ? accent : .secondary
                ) {
                    rack.toggleFavorite(plugin)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: Text(favoriteAction)) {
                rack.toggleFavorite(plugin)
            }
        }
    }

    private func present() {
        search = ""
        visible = true
        if rack.session != nil && (rack.catalog.isEmpty || PluginCatalog.needsRefresh) {
            rack.scan()
        }
    }

    private func choose(_ plugin: Plugin) {
        visible = false
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
            rack.add(plugin, openEditor: openEditor)
        }
    }
}
