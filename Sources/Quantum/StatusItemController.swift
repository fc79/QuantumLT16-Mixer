// The menu bar icon and the popover with the mixer, the only screen of the app.
// The icon is there only while the card is plugged in.
//
// Every close of the popover is decided here, as in RoomEQ: on macOS 26 AppKit's
// own `.transient` behaviour fights with the click on the icon.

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
    private var monitors: [Any] = []
    /// Opened from the Finder without the card: the icon stays until it closes.
    private var isForced = false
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
        // Until the card is found; also, macOS remembers it from the last time.
        statusItem.isVisible = false
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        observeIcon()
        observeCard()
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

    private func observeCard() {
        withObservationTracking {
            showIcon(ifCard: model.isCardPresent)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeCard() }
        }
    }

    private func showIcon(ifCard isPresent: Bool) {
        if !isPresent && !isForced { popover.close() }
        let isVisible = isPresent || isForced
        if statusItem.isVisible != isVisible { statusItem.isVisible = isVisible }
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
        installMonitors()
        DispatchQueue.main.async { [weak self] in self?.makePanelKey() }
    }

    func close() { popover.close() }

    /// Also without the card: to read why, or to quit.
    func openAnyway() {
        isForced = true
        showIcon(ifCard: model.isCardPresent)
        // The icon needs a moment to take its place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.open() }
    }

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
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        isForced = false
        showIcon(ifCard: model.isCardPresent)
    }

    /// Esc closes the settings, or answers a question, or closes the mixer. A
    /// name or a value being typed takes it by itself.
    #if DEBUG
    /// During `MixerCheck`, someone may be using the Mac: their clicks are counted
    /// and do not close the mixer.
    var clicksElsewhere: Int?
    #endif

    private func clickedElsewhere() {
        #if DEBUG
        if let clicksElsewhere { return self.clicksElsewhere = clicksElsewhere + 1 }
        #endif
        popover.close()
    }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        // Clicks in other apps.
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in Task { @MainActor in self?.clickedElsewhere() }
        }
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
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
        monitors = [outside, escape].compactMap { $0 }
    }

    #if DEBUG
    var isAsking: Bool { model.question != nil }
    var isIconVisible: Bool { statusItem.isVisible }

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

/// The first click moves a control even if the app is not active yet.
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
