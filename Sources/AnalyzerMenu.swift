import SwiftUI

struct AnalyzerMenu: View {
    enum Display {
        case meter, spectrum
    }

    @Bindable var rack: Rack
    let display: Display

    var body: some View {
        switch display {
        case .meter:
            AnalyzerHeightPicker(sizes: .meter, height: $rack.meterHeight)
            durationMenu("RMS window", selection: $rack.rmsMilliseconds, values: [100, 300, 500, 700, 1000, 2000, 5000], unit: "ms")
            Toggle("Peak Hold", isOn: $rack.holdEnabled)
            durationMenu("Hold time", selection: $rack.holdSeconds, values: [0.5, 1, 2, 3, 5, 10], unit: "sec")
                .disabled(!rack.holdEnabled)
            Button("Reset Peak and RMS") { rack.resetMeters() }
        case .spectrum:
            AnalyzerHeightPicker(sizes: .spectrum, height: $rack.spectrumHeight)
            Toggle("Spectrum Trail", isOn: $rack.spectrumTrail)
            Picker("FFT size", selection: $rack.spectrumSize) {
                ForEach(SpectrumAnalyzer.FFT_SIZES, id: \.self) { size in
                    Text(String(size)).tag(size)
                }
            }
            .pickerStyle(.menu)
        }
        Divider()
        Picker("Refresh rate (both)", selection: $rack.analyzerFPS) {
            ForEach(SpectrumAnalyzer.FRAME_RATES, id: \.self) { fps in
                Text("\(fps) FPS").tag(fps)
            }
        }
        .pickerStyle(.menu)
        if rack.showMeter && rack.showSpectrum {
            Button("Swap Analyzers") { rack.spectrumFirst.toggle() }
        }
        Toggle("Always Keep Analyzers Dark", isOn: $rack.alwaysDarkAnalyzers)
        Divider()
        Toggle("Show dB Meter", isOn: $rack.showMeter)
        Toggle("Show Output Spectrum", isOn: $rack.showSpectrum)
    }

    /** Include custom values entered in Settings alongside the quick choices. */
    private func durationMenu(_ title: String, selection: Binding<Double>, values: [Double], unit: String) -> some View {
        let options = values.contains(selection.wrappedValue) ? values : (values + [selection.wrappedValue]).sorted()
        return Picker(title, selection: selection) {
            ForEach(options, id: \.self) { value in
                Text("\(value.formatted(.number.grouping(.never))) \(unit)").tag(value)
            }
        }
        .pickerStyle(.menu)
    }
}
