import AppKit
import ScreenSaver
import SwiftUI

@objc(ParkWaitSaverView)
final class ParkWaitSaverView: ScreenSaverView {
    private let model = SaverModel()
    private var host: NSHostingView<WaitBoardView>?
    private var sheet: NSWindow?
    private var addressField: NSTextField?
    private var keyField: NSSecureTextField?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private func setUp() {
        animationTimeInterval = 1.0
        wantsLayer = true
        let h = NSHostingView(rootView: WaitBoardView(model: model))
        h.frame = bounds
        h.autoresizingMask = [.width, .height]
        addSubview(h)
        host = h
        model.reloadSettings()
        if !isPreview {
            DistributedNotificationCenter.default().addObserver(
                self,
                selector: #selector(screenSaverWillStop(_:)),
                name: NSNotification.Name("com.apple.screensaver.willstop"),
                object: nil)
        }
    }

    override func startAnimation() {
        super.startAnimation()
        model.start()
    }

    override func stopAnimation() {
        super.stopAnimation()
        model.stop()
    }

    override func animateOneFrame() {
        // SwiftUI redraws itself; nothing to do per frame.
    }

    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }

    @objc private func screenSaverWillStop(_ note: Notification) {
        model.stop()
    }

    // MARK: Options sheet

    override var hasConfigureSheet: Bool { true }

    override var configureSheet: NSWindow? {
        let settings = SaverSettings.load()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 210),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: false)
        window.title = "Park Pulse"
        guard let content = window.contentView else { return nil }

        let intro = NSTextField(wrappingLabelWithString:
            "Home server address and key. Leave both blank to use ThemeParks.wiki.")
        intro.frame = NSRect(x: 20, y: 150, width: 440, height: 40)

        let addressLabel = NSTextField(labelWithString: "Address")
        addressLabel.alignment = .right
        addressLabel.frame = NSRect(x: 20, y: 114, width: 70, height: 20)

        let address = NSTextField(string: settings.address)
        address.placeholderString = "IP or host, optional :port"
        address.frame = NSRect(x: 100, y: 110, width: 360, height: 24)

        let keyLabel = NSTextField(labelWithString: "Key")
        keyLabel.alignment = .right
        keyLabel.frame = NSRect(x: 20, y: 76, width: 70, height: 20)

        let key = NSSecureTextField(frame: NSRect(x: 100, y: 72, width: 360, height: 24))
        key.stringValue = settings.key
        key.placeholderString = "pw1.\u{2026}"

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelOptions(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 270, y: 18, width: 90, height: 32)

        let save = NSButton(title: "Save", target: self, action: #selector(saveOptions(_:)))
        save.keyEquivalent = "\r"
        save.frame = NSRect(x: 370, y: 18, width: 90, height: 32)

        for v in [intro, addressLabel, address, keyLabel, key, cancel, save] as [NSView] {
            content.addSubview(v)
        }
        window.initialFirstResponder = address

        addressField = address
        keyField = key
        sheet = window
        return window
    }

    @objc private func saveOptions(_ sender: Any?) {
        let settings = SaverSettings(address: addressField?.stringValue ?? "",
                                     key: keyField?.stringValue ?? "")
        settings.save()
        model.reloadSettings()
        closeSheet()
    }

    @objc private func cancelOptions(_ sender: Any?) {
        closeSheet()
    }

    private func closeSheet() {
        guard let window = sheet else { return }
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.close()
        }
        sheet = nil
        addressField = nil
        keyField = nil
    }
}
