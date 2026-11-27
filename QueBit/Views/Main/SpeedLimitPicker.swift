import SwiftUI

/// Speed limit choices shared by every limit control. Values are bytes/s; 0 = unlimited.
enum SpeedPresets {
    static let kib: Int64 = 1024
    static let mib: Int64 = 1024 * 1024

    static let values: [Int64] = [
        10 * kib, 50 * kib, 100 * kib, 256 * kib, 512 * kib,
        1 * mib, 2 * mib, 5 * mib, 10 * mib, 20 * mib, 50 * mib, 100 * mib,
    ]

    /// "10 МБ/с" / "512 КБ/с" / "Unlimited" — binary units, so presets read as round numbers.
    static func title(_ bytesPerSecond: Int64) -> String {
        guard bytesPerSecond > 0 else { return String(localized: "Unlimited") }
        let size = bytesPerSecond.formatted(.byteCount(style: .memory))
        return String(localized: "\(size)/s", comment: "Transfer speed, e.g. 1.2 MB/s")
    }
}

/// Pop-up with common limits, "Unlimited" and "Other…". The pop-up always shows the current value
/// ("5 МБ/с"); "Other…" swaps in a bordered, focused number field with a unit pop-up until Return
/// or leaving the field.
struct SpeedLimitPicker: View {
    let title: LocalizedStringKey
    @Binding var bytesPerSecond: Int64

    @State private var editing = false
    @State private var number: Double = 0
    @State private var unit: Int64 = SpeedPresets.mib
    @FocusState private var fieldFocused: Bool

    var body: some View {
        LabeledContent(title) {
            if editing {
                HStack(spacing: 6) {
                    TextField("Speed", value: $number, format: .number.precision(.fractionLength(0...1)))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 80)
                        .multilineTextAlignment(.trailing)
                        .focused($fieldFocused)
                        .onSubmit(commit)
                    Picker("Unit", selection: $unit) {
                        Text("KB/s").tag(SpeedPresets.kib)
                        Text("MB/s").tag(SpeedPresets.mib)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Done", action: commit)
                }
                .onChange(of: fieldFocused) { _, focused in if !focused { commit() } }
            } else {
                Menu {
                    Button("Unlimited") { bytesPerSecond = 0 }
                    Divider()
                    ForEach(SpeedPresets.values, id: \.self) { value in
                        Button(SpeedPresets.title(value)) { bytesPerSecond = value }
                    }
                    Divider()
                    Button("Other…", action: beginEditing)
                } label: {
                    Text(SpeedPresets.title(bytesPerSecond))
                }
                .fixedSize()
            }
        }
    }

    private func beginEditing() {
        unit = bytesPerSecond > 0 && bytesPerSecond < SpeedPresets.mib ? SpeedPresets.kib : SpeedPresets.mib
        number = bytesPerSecond > 0 ? Double(bytesPerSecond) / Double(unit) : 0
        editing = true
        Task { @MainActor in fieldFocused = true }
    }

    private func commit() {
        guard editing else { return }
        bytesPerSecond = Int64(max(number, 0) * Double(unit))
        editing = false
    }
}

/// Status bar speed with a click-to-pick global limit menu (like Transmission / µTorrent).
struct SpeedLimitMenu: View {
    let direction: Direction
    let speed: Int64
    let limit: Int64
    let apply: (Int64) -> Void

    enum Direction { case download, upload }

    var body: some View {
        Menu {
            Section(direction == .download ? "Download limit" : "Upload limit") {
                Toggle(isOn: Binding(get: { limit <= 0 }, set: { if $0 { apply(0) } })) { Text("Unlimited") }
                ForEach(SpeedPresets.values, id: \.self) { value in
                    Toggle(isOn: Binding(get: { limit == value }, set: { if $0 { apply(value) } })) {
                        Text(SpeedPresets.title(value))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: direction == .download ? "arrow.down" : "arrow.up")
                    .foregroundStyle(direction == .download ? Color("StatusDownloading") : Color("StatusSeeding"))
                Text(Fmt.speed(speed, showZero: true))
                if limit > 0 {
                    Text(verbatim: "(\(SpeedPresets.title(limit)))").foregroundStyle(.tertiary)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(direction == .download ? Text("Click to set the global download limit") : Text("Click to set the global upload limit"))
    }
}
