// The menu bar icon and the popover with the mixer, the only screen of the app.
// It stays open while other apps are used: only the icon and Esc close it.

import AppKit
import Observation
import OutputModel
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: OutputModel
    private let login = LoginItem()
    private let screen = MixerScreen()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var escape: Any?
    /// As asked by the mixer; the screen may allow less.
    private var size = CGSize(width: 940, height: 427)

    init(model: OutputModel) {
        self.model = model
        super.init()
        let host = MixerHost(rootView: MixerView(output: model, login: login, screen: screen) { [weak self] size in
            // Not while SwiftUI is updating the view.
            DispatchQueue.main.async {
                self?.size = size
                self?.fit()
            }
        })
        // Inside another view, or it would also set the size of the popover:
        // only `fit` does.
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        let content = NSViewController()
        content.view = NSView(frame: NSRect(origin: .zero, size: size))
        host.frame = content.view.bounds
        content.view.addSubview(host)
        popover.contentViewController = content
        popover.contentSize = size
        popover.behavior = .applicationDefined
        popover.delegate = self
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        observeIcon()
        let center = NotificationCenter.default
        // Activation can arrive after the popover is shown.
        center.addObserver(self, selector: #selector(makePanelKey), name: NSApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(updateVisibility), name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        center.addObserver(self, selector: #selector(fit), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func observeIcon() {
        withObservationTracking {
            statusItem.button?.image = OutputIcon.image(for: model.look)
            statusItem.button?.setAccessibilityLabel("Quantum: \(model.statusText)")
            statusItem.button?.toolTip = "Quantum: \(model.statusText)"
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeIcon() }
        }
    }

    // MARK: Popover

    var panelWindow: NSWindow? { popover.contentViewController?.view.window }

    @objc private func toggle() {
        if popover.isShown { popover.close() } else { open() }
    }

    func open() {
        guard let button = statusItem.button, !popover.isShown else { return }
        login.refresh()
        fit()
        model.setVisible(true)
        NSApp.activateNow()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        makePanelKey()
        button.highlight(true)
        installEscape()
        DispatchQueue.main.async { [weak self] in self?.makePanelKey() }
    }

    func close() { popover.close() }

    /// As wide as the open groups, within the screen: past that they scroll.
    @objc private func fit() {
        guard let screen = (statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let new = NSSize(width: min(size.width, screen.width - 24), height: min(size.height, screen.height - 24))
        if popover.contentSize != new { popover.contentSize = new }
    }

    /// A name, a value or the settings, open above the mixer.
    private var hasInnerPopover: Bool { panelWindow?.childWindows?.contains { $0.isVisible && $0.className.contains("Popover") } ?? false }

    @objc private func makePanelKey() {
        guard popover.isShown, !hasInnerPopover, let window = panelWindow, !window.isKeyWindow else { return }
        window.makeKey()
    }

    /// Covered, or on another desktop: no meters.
    @objc private func updateVisibility(_ notification: Notification) {
        guard popover.isShown, let window = panelWindow, notification.object as? NSWindow === window else { return }
        model.mixer.setVisible(window.occlusionState.contains(.visible))
    }

    func popoverDidClose(_ notification: Notification) {
        screen.showsSettings = false
        model.setVisible(false)
        statusItem.button?.highlight(false)
        escape.map(NSEvent.removeMonitor)
        escape = nil
    }

    /// Esc closes the settings, or answers a question, or closes the mixer. A
    /// name or a value being typed takes it by itself.
    private func installEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let event = event
            let swallow = MainActor.assumeIsolated {
                guard let self, event.keyCode == 53 else { return false }
                if self.screen.showsSettings { self.screen.showsSettings = false; return true }
                guard let window = self.panelWindow, event.window === window,
                      !self.hasInnerPopover else { return false }
                if self.model.question != nil { self.model.answer(false) } else { self.popover.close() }
                return true
            }
            return swallow ? nil : event
        }
    }

    #if DEBUG
    var isAsking: Bool { model.question != nil }

    /// What VoiceOver finds in the mixer. SwiftUI's elements answer the
    /// messages of NSAccessibility without declaring the protocol.
    func printAccessibility(_ element: NSObject, depth: Int = 0) {
        func read(_ name: String) -> Any? {
            element.responds(to: NSSelectorFromString(name)) ? element.value(forKey: name) : nil
        }
        let texts = ["accessibilityRole", "accessibilityLabel", "accessibilityValue", "accessibilityValueDescription"].map { name in
            read(name).map { "\($0)" } ?? ""
        }
        let isEnabled = (read("isAccessibilityEnabled") as? Bool) ?? true
        print("AX", String(repeating: "  ", count: depth) + texts.joined(separator: " | "), isEnabled ? "" : "(disabled)")
        guard depth < 12 else { return }
        for case let child as NSObject in read("accessibilityChildren") as? [Any] ?? [] {
            printAccessibility(child, depth: depth + 1)
        }
    }
    #endif
}

/// The first click after using another app already moves a control.
private final class MixerHost: NSHostingView<MixerView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// `activate()` does not guarantee activation, and the first click in the
/// panel would be lost; the deprecated call does. Hidden behind a protocol to
/// avoid the warning.
@MainActor
private protocol ForcedActivation {
    func activate(ignoringOtherApps flag: Bool)
}

extension NSApplication: ForcedActivation {
    func activateNow() { (self as ForcedActivation).activate(ignoringOtherApps: true) }
}
