import SwiftUI

struct AnalyzerHeightPicker: View {
    let sizes: AnalyzerHeight
    @Binding var height: Int

    var body: some View {
        Picker(sizes.title, selection: $height) {
            Text("Compact (\(sizes.compact) pt)").tag(sizes.compact)
            Text("Normal (\(sizes.normal) pt)").tag(sizes.normal)
            Text("Large (\(sizes.large) pt)").tag(sizes.large)
            Text("Extra Large (\(sizes.extraLarge) pt)").tag(sizes.extraLarge)
            if ![sizes.compact, sizes.normal, sizes.large, sizes.extraLarge].contains(height) {
                Text("Custom (\(height) pt)").tag(height)
            }
        }
        .pickerStyle(.menu)
    }
}
