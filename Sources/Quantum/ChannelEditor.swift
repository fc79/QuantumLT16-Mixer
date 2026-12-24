// Name, icon and color of a channel.

import AppKit
import OutputModel
import SwiftUI
import UCNetCore

struct ChannelEditor: View {
    let model: MixerModel
    let channel: Channel
    let close: () -> Void
    @State private var name = ""
    @FocusState private var isFocused: Bool

    /// 0xAABBGGRR
    private static let palette: [(UInt32, String)] = [
        (0xFF2A2AFF, String(localized: "Rosso")), (0xFF1F8CFF, String(localized: "Arancione")), (0xFF1CF0D7, String(localized: "Lime")),
        (0xFF2AFC38, String(localized: "Verde")), (0xFFE6D22A, String(localized: "Azzurro")), (0xFFF01F11, String(localized: "Blu")),
        (0xFFFF2A94, String(localized: "Porpora")), (0xFFB46EFF, String(localized: "Rosa")),
    ]

    var body: some View {
        let state = model[channel]
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: state.label).font(.headline)
            HStack {
                TextField("Nome", text: $name).textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                    .onSubmit { model.rename(channel, to: name); close() }
                Button("Rinomina") { model.rename(channel, to: name); close() }.disabled(name == state.name)
            }
            HStack {
                Text("Icona")
                Menu {
                    Button("Nessuna") { model.setIcon(channel, to: "") }
                    Divider()
                    ForEach(ChannelIcon.categories) { category in
                        Menu(category.name) {
                            ForEach(category.icons) { icon in
                                Button(icon.emoji + "  " + icon.name) { model.setIcon(channel, to: icon.id) }
                            }
                        }
                    }
                } label: {
                    Text(verbatim: [ChannelIcon.emoji(for: state.icon), ChannelIcon.name(for: state.icon)].compactMap { $0 }.joined(separator: "  "))
                }
                .accessibilityLabel("Icona")
                .accessibilityValue(ChannelIcon.name(for: state.icon))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Colore")
                HStack(spacing: 6) {
                    swatch(nil, String(localized: "Nessuno"))
                    ForEach(Self.palette, id: \.0) { swatch($0.0, $0.1) }
                    ColorPicker("Altro colore", selection: Binding(get: { state.color.map(Color.init(channel:)) ?? .gray }, set: pick), supportsOpacity: false)
                        .labelsHidden().help("Altro colore")
                }
            }
            if case .line(let number) = channel {
                let neighbour = model[.line(number.isMultiple(of: 2) ? number - 1 : number + 1)].label
                Toggle("Coppia stereo con \(neighbour)", isOn: Binding(get: { state.isOn(.link) }, set: { _ in model.toggleLink(number) }))
                    .toggleStyle(.switch).tint(.switchBlue)
                    .disabled(!model.canControl || state.isDisabled)
                    .accessibilityLabel("Coppia stereo con \(neighbour)")
            }
            Text("Vale anche in Universal Control.").font(.callout).foregroundStyle(Color.soft)
        }
        .controlSize(.large)
        .padding(16)
        .frame(width: 420)
        .background(TakesKeyboard { isFocused = true })
        .onAppear { name = state.name }
    }

    private func swatch(_ color: UInt32?, _ title: String) -> some View {
        let isChosen = model[channel].color == color
        return Button { model.setColor(channel, to: color) } label: {
            RoundedRectangle(cornerRadius: 6).fill(color.map(Color.init(channel:)) ?? Color.control)
                .overlay { if isChosen { Image(systemName: "checkmark").bold().foregroundStyle(color.map(Color.ink) ?? .primary) } }
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isChosen ? Color.primary : .edge, lineWidth: isChosen ? 2 : 1))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(PressStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func pick(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
        func byte(_ part: CGFloat) -> UInt32 { UInt32((min(1, max(0, part)) * 255).rounded()) }
        model.setColor(channel, to: 0xFF00_0000 | byte(rgb.blueComponent) << 16 | byte(rgb.greenComponent) << 8 | byte(rgb.redComponent))
    }
}
