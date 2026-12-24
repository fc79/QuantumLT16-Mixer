// The app has no menu bar of its own, but the text fields take copy and paste
// from here, and Cmd+Q works.

import AppKit

@MainActor
enum AppMenu {
    static func make() -> NSMenu {
        func menu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            item.submenu = menu
            return item
        }
        let bar = NSMenu()
        bar.addItem(menu("Quantum", [(String(localized: "Esci da Quantum"), #selector(NSApplication.terminate(_:)), "q")]))
        bar.addItem(menu(String(localized: "Modifica"), [
            (String(localized: "Taglia"), #selector(NSText.cut(_:)), "x"), (String(localized: "Copia"), #selector(NSText.copy(_:)), "c"),
            (String(localized: "Incolla"), #selector(NSText.paste(_:)), "v"), (String(localized: "Seleziona tutto"), #selector(NSText.selectAll(_:)), "a"),
        ]))
        return bar
    }
}
