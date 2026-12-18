import SwiftUI

@main struct SetupCheck {
    @MainActor static func main() async throws {
        let suite = "TranscribeBar.SetupCheck." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = StartPreferences(defaults:defaults)
        precondition(prefs.shouldPresent && prefs.mode == 0)
        prefs.finish(nil)
        precondition(!prefs.shouldPresent && prefs.mode == 0)
        for mode in 0...2 {
            prefs.finish(mode)
            let next = StartPreferences(defaults:defaults)
            precondition(next.mode == mode && !next.shouldPresent)
            precondition(AudioAccess.microphone.needed(mode) == (mode != 2))
            precondition(AudioAccess.system.needed(mode) == (mode != 0))
        }
        prefs.finish(nil)
        precondition(prefs.mode == 2)
        print("First launch, skip, input preferences and permissions by mode OK")
        guard CommandLine.arguments.contains("--ui") else { return }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let statuses:[AudioAccess:AudioAccess.Status] = [.microphone:.ready,.system:.pending]
        let view = NSHostingView(rootView:SetupGuide(mode:1,finish:{ _ in },preview:statuses).preferredColorScheme(.light))
        view.setFrameSize(view.fittingSize)
        let window = NSWindow(contentRect:view.bounds,styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = view
        window.center()
        window.orderFront(nil)
        try await Task.sleep(for:.milliseconds(600))
        print("Guide size",view.bounds.size)
        precondition(view.bounds.height <= 630 && view.bounds.width == 600)
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/setup.png"))
    }
}
