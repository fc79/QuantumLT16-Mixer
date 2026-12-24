// The mixer window. While it is open the app also has a Dock icon and a menu
// bar, or the window could not be found again behind the others.

import AppKit
import OutputModel
import SwiftUI

@MainActor
final class MixerWindow: NSObject, NSWindowDelegate {
    private let model: OutputModel
    private(set) var window: NSWindow?

    init(model: OutputModel) { self.model = model }

    func show() {
        let window = window ?? make()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = Self.appIcon
        NSApp.activateNow()
        window.makeKeyAndOrderFront(nil)
        updateVisibility()
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        window.title = String(localized: "Quantum: mixer")
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: MixerView(output: model))
        host.sizingOptions = .minSize
        window.contentView = host
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("mixer")
        return window
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        model.mixer.setVisible(false, for: .window)
        NSApp.setActivationPolicy(.accessory)
    }

    /// Covered, minimized or on another desktop: no meters.
    func windowDidChangeOcclusionState(_ notification: Notification) { updateVisibility() }

    private func updateVisibility() {
        guard let window else { return }
        model.mixer.setVisible(window.isVisible && window.occlusionState.contains(.visible), for: .window)
    }

    // MARK: App

    /// Also gives the text fields their copy and paste.
    static func makeMenu() -> NSMenu {
        func menu(_ title: String, _ items: [(String, Selector, String)?]) -> NSMenuItem {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            for entry in items {
                if let (title, action, key) = entry { menu.addItem(withTitle: title, action: action, keyEquivalent: key) } else { menu.addItem(.separator()) }
            }
            item.submenu = menu
            return item
        }
        let bar = NSMenu()
        bar.addItem(menu("Quantum", [
            (String(localized: "Nascondi Quantum"), #selector(NSApplication.hide(_:)), "h"), nil,
            (String(localized: "Esci da Quantum"), #selector(NSApplication.terminate(_:)), "q"),
        ]))
        bar.addItem(menu(String(localized: "Modifica"), [
            (String(localized: "Taglia"), #selector(NSText.cut(_:)), "x"), (String(localized: "Copia"), #selector(NSText.copy(_:)), "c"),
            (String(localized: "Incolla"), #selector(NSText.paste(_:)), "v"), (String(localized: "Seleziona tutto"), #selector(NSText.selectAll(_:)), "a"),
        ]))
        bar.addItem(menu(String(localized: "Finestra"), [
            (String(localized: "Contrai"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            (String(localized: "Chiudi"), #selector(NSWindow.performClose(_:)), "w"),
        ]))
        return bar
    }

    /// The two speakers of the menu bar icon, on blue.
    private static let appIcon = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { _ in
        NSColor(srgbRed: 0.04, green: 0.38, blue: 0.82, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 24, y: 24, width: 208, height: 208), xRadius: 46, yRadius: 46).fill()
        MainActor.assumeIsolated {
            let glyph = OutputIcon.image(for: .stereo, width: 150)
            let white = NSImage(size: glyph.size, flipped: false) { rect in
                glyph.draw(in: rect)
                NSColor.white.set()
                rect.fill(using: .sourceIn)
                return true
            }
            white.draw(at: NSPoint(x: 53, y: 60), from: .zero, operation: .sourceOver, fraction: 1)
        }
        return true
    }
}
