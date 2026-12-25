import AppKit
import Testing
@testable import ClipBarCore

@MainActor
@Suite("Menu bar icon")
struct MenuBarIconTests {
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "com.rafay.barkit.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        body(defaults)
        defaults.removePersistentDomain(forName: suite)
    }

    @Test("Shown until the user hides it, and the choice is remembered")
    func remembersChoice() {
        withDefaults { defaults in
            defaults.set(true, forKey: "menuBarHidingExplained") // no message during tests
            let icon = MenuBarIcon(defaults: defaults)
            #expect(icon.isVisible && icon.statusItem.isVisible)
            #expect(!icon.shouldOpenAtLaunch)
            var closed = 0
            icon.onHide = { closed += 1 }
            icon.setWanted(false)
            icon.setWanted(false)
            #expect(closed == 1)
            #expect(!icon.isVisible && !icon.statusItem.isVisible)

            let next = MenuBarIcon(defaults: defaults)
            #expect(!next.isWanted && !next.statusItem.isVisible)
            next.setWanted(true)
            #expect(next.statusItem.isVisible)
            #expect(MenuBarIcon(defaults: defaults).isWanted)
        }
    }

    @Test("Comes back only while it is needed")
    func neededWhileHidden() {
        withDefaults { defaults in
            defaults.set(false, forKey: "showInMenuBar")
            let icon = MenuBarIcon(defaults: defaults)
            icon.isNeeded = true
            #expect(icon.statusItem.isVisible && !icon.isWanted)
            icon.isNeeded = false
            #expect(!icon.statusItem.isVisible)
        }
    }

    @Test("Without an icon the panel is still completely on the screen")
    func placeWithoutIcon() throws {
        let area = NSRect(x: -1440, y: 100, width: 1440, height: 800) // a second screen on the left
        let corner = NSRect(x: area.maxX, y: area.maxY, width: 0, height: 0)
        let card = MenuBarIcon.cardFrame(size: NSSize(width: 300, height: 400), under: corner, in: area, gap: 6)
        #expect(card == NSRect(x: -308, y: 494, width: 300, height: 400))

        try #require(NSScreen.main != nil)
        withDefaults { defaults in
            defaults.set(false, forKey: "showInMenuBar")
            let icon = MenuBarIcon(defaults: defaults)
            let frame = icon.cardFrame(size: NSSize(width: 300, height: 400), gap: 6)
            #expect(NSScreen.screens.contains { $0.visibleFrame.contains(frame) })
            #expect(!icon.contains(NSPoint(x: frame.midX, y: frame.maxY + 10)))
        }
    }

    @Test("Every icon is 14 points tall, centred in the same 18 point square", arguments: ["clipboardRounded", "clipboardCircle", "stackedCards"])
    func sameSize(name: String) {
        let image = MenuBarIconTests.icons[name]!
        #expect(image.size == NSSize(width: 18, height: 18))
        let box = visibleBox(image)
        #expect(abs(box.height - 14) <= 0.3, "\(name) is \(box.height) tall")
        #expect(box.width <= 18 && abs(box.midY - 9) <= 0.3 && abs(box.midX - 9) <= 0.5, "\(name) sits at \(box)")
    }

    private func visibleBox(_ image: NSImage) -> NSRect {
        let scale = 20, side = 18 * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        var minX = side, maxX = -1, minY = side, maxY = -1
        for y in 0..<side {
            for x in 0..<side where rep.bitmapData![y * rep.bytesPerRow + x * 4 + 3] > 100 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        let s = CGFloat(scale)
        return NSRect(x: CGFloat(minX) / s, y: CGFloat(side - 1 - maxY) / s, width: CGFloat(maxX - minX + 1) / s, height: CGFloat(maxY - minY + 1) / s)
    }

    static let icons: [String: NSImage] = ["clipboardRounded": StatusBarController.makeMenuBarIcon(style: .clipboardRounded), "clipboardCircle": StatusBarController.makeMenuBarIcon(style: .clipboardCircle), "stackedCards": StatusBarController.makeMenuBarIcon(style: .stackedCards)]
}
