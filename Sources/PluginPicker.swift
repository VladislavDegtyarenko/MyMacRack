import SwiftUI

struct PluginPicker: View {
    @Bindable var rack: Rack
    @Environment(\.colorScheme) private var scheme
    @State private var visible = false
    @State private var search = ""
    @State private var format = "All"

    var body: some View {
        Button {
            search = ""
            visible = true
            if rack.catalog.isEmpty {
                rack.scan()
            }
        } label: {
            Label("Add Effect", systemImage: "plus").fontWeight(.semibold)
                .foregroundStyle(Color.accent(scheme))
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Color.accent(scheme).opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $visible) {
            VStack(spacing: 10) {
                TextField("Search effects or manufacturers", text: $search)
                Picker("Format", selection: $format) {
                    ForEach(["All", "AU", "CLAP", "VST3"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented).labelsHidden()

                List(rack.catalog.filter { plugin in
                    (format == "All" || format == plugin.format) &&
                    (search.isEmpty || (plugin.name + " " + plugin.vendor).localizedCaseInsensitiveContains(search))
                }, id: \.self) { plugin in
                    Button {
                        rack.effects.append(Effect(plugin: plugin))
                        visible = false
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(plugin.name).lineLimit(1)
                                Text(plugin.vendor).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(plugin.format).font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }

                HStack {
                    if rack.scanning {
                        ProgressView().controlSize(.small)
                        Text("Scanning plug-ins…")
                    } else {
                        Text("\(rack.catalog.count) effects · \(rack.skipped) skipped")
                    }
                    Spacer()
                    Button("Rescan") { rack.scan() }.disabled(rack.scanning)
                }.font(.caption)
            }.padding(14).frame(width: 336, height: 382)
        }
    }
}
