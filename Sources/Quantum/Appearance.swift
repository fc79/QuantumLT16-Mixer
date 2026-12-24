// Colors and small parts used everywhere.

import AppKit
import OutputModel
import SwiftUI

extension Color {
    static let muteRed = Color(light: 0xC42B26, dark: 0xC42B26)
    static let switchBlue = Color(light: 0x0A62D0, dark: 0x0A62D0)
    static let faderBlue = Color(light: 0x0A62D0, dark: 0x2F7DE8)
    /// Secondary text; the system one is too pale on the background.
    static let soft = Color(light: 0x55565B, dark: 0xB9BAC0)
    static let redText = Color(light: 0xB3221D, dark: 0xFF8F88)
    static let warning = Color(light: 0x8A4B00, dark: 0xFFBF66)
    static let edge = Color(light: 0x85868D, dark: 0x85868D)
    static let control = Color(light: 0xFFFFFF, dark: 0x47484D)

    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

/// Like `.plain`, but does not fade a disabled button: it must stay readable.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A question over the dimmed mixer.
struct QuestionCard: View {
    let question: OutputModel.Question
    let answer: (Bool) -> Void
    @AccessibilityFocusState private var isCancelFocused: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
            VStack(alignment: .leading, spacing: 10) {
                Text("Spegnere il mixer?").font(.headline)
                Text(question.message).fixedSize(horizontal: false, vertical: true)
                Button { answer(true) } label: {
                    Text("Spegni il mixer").frame(maxWidth: .infinity)
                }
                Button { answer(false) } label: { Text("Annulla").frame(maxWidth: .infinity) }
                    // Return gives the safe answer; Esc too (StatusItemController).
                    .keyboardShortcut(.defaultAction)
                    .accessibilityFocused($isCancelFocused)
            }
            .controlSize(.large)
            .padding(16)
            .frame(maxWidth: 330)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
            .padding(16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { isCancelFocused = true }
    }
}
