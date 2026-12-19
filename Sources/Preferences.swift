import SwiftUI

struct Preferences: View {
    @Bindable var rack: Rack
    @ObservedObject var updates: Updates
    let preview: () -> Void
    let about: () -> Void
    @State private var rms = ""
    @State private var hold = ""

    var body: some View {
        Form {
            Section("Metering") {
                numberField("RMS window", text: $rms, unit: "ms", value: $rack.rmsMilliseconds)
                Toggle("Peak Hold", isOn: $rack.holdEnabled)
                numberField("Hold time", text: $hold, unit: "sec", value: $rack.holdSeconds)
                    .disabled(!rack.holdEnabled)
                if !valid(rms, unit: "ms") || !valid(hold, unit: "sec") {
                    Text("Enter a positive number. RMS supports up to 5,000 ms.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Plugin management") {
                Picker("On load failure", selection: $rack.isAutoBypass) {
                    Text("Mute & Ask").tag(false)
                    Text("Auto Bypass").tag(true)
                }
                Picker("Global Bypass", selection: $rack.globalBypassMode) {
                    Text("Dry signal (keeps plug-in delay when bypassed)").tag(GlobalBypassMode.dry)
                    Text("Bypass without plug-in delay").tag(GlobalBypassMode.undelayed)
                }
                Text("With plug-in delay removed, turning Global Bypass on or off can cause a click or a brief jump in playback.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            Section("Appearance") {
                Picker("Theme", selection: $rack.theme) {
                    ForEach(Theme.allCases, id: \.self) { theme in
                        Text(theme.rawValue).tag(theme)
                    }
                }
                .pickerStyle(.menu)
                if rack.session == nil {
                    Toggle("Animate demo meters", isOn: $rack.isAnimating)
                    Picker("Preview state", selection: $rack.scene) {
                        ForEach(SceneState.allCases, id: \.self) { state in
                            Text(state.rawValue).tag(state)
                        }
                    }
                }
                Button("Show panel", action: preview)
                Text(rack.session == nil ? "Design preview" : "Click the power button next to MyMacRack to process system audio. Click again to restore direct playback.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            if updates.isConfigured {
                Section("Updates") {
                    Toggle("Automatically check for updates", isOn: Binding(
                        get: { updates.automatic }, set: updates.setAutomatic
                    ))
                    .toggleStyle(.checkbox)
                    Button("Check for Updates…", action: updates.check)
                        .disabled(!updates.canCheck)
                }
            }
            HStack {
                Button("About MyMacRack", action: about)
                Spacer()
                Button("Quit MyMacRack") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .formStyle(.grouped).frame(width: 420, height: 624)
        .onAppear {
            rms = rack.rmsMilliseconds.formatted(.number.grouping(.never))
            hold = rack.holdSeconds.formatted(.number.grouping(.never))
        }
    }

    /** Accept either decimal separator without treating a comma as grouping. */
    private func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    /** Keep invalid input out of the preview model. */
    private func valid(_ text: String, unit: String) -> Bool {
        guard let amount = number(text) else { return false }
        return amount.isFinite && amount > 0 && (unit != "ms" || amount <= 5000)
    }

    private func numberField(_ title: String, text: Binding<String>, unit: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            TextField(title, text: text)
                .labelsHidden().textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).frame(width: 86)
                .onChange(of: text.wrappedValue) {
                    if valid(text.wrappedValue, unit: unit), let parsed = number(text.wrappedValue) {
                        value.wrappedValue = parsed
                    }
                }
            Text(unit).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
        }
    }
}
