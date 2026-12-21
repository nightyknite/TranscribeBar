import SwiftUI

@main struct PanelCheck {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        UserDefaults.standard.register(defaults:["guideCompleted":true])
        let suite = "PanelCheck." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        let root = FileManager.default.temporaryDirectory.appending(path:suite)
        defer { defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:root) }
        let path = root.appending(path:"meetings.json")
        let s = Store(path:path,defaults:defaults)
        s.options = RecognitionOptions(defaults)
        #if WHISPER
        s.turbo.installed = false
        #endif
        let main = NSWindow(contentRect:NSRect(x:80,y:80,width:1050,height:690),styleMask:[.titled,.miniaturizable],backing:.buffered,defer:false)
        main.contentView = NSHostingView(rootView:Main(s:s,offerGuide:true).foregroundStyle(ink).tint(pine).preferredColorScheme(.light))
        main.orderFront(nil)
        try await Task.sleep(for:.milliseconds(300))
        guard s.mainWindow === main else { throw Issue("Window reference missing") }
        guard s.mini != nil else { throw Issue("Automatic launcher missing") }
        s.overlay()
        try await Task.sleep(for:.milliseconds(800))
        guard let mini = s.mini, let captions = s.panel else { throw Issue("Panel missing") }
        precondition(mini.frame.height == 206)
        print("visible",mini.isVisible,captions.isVisible,"minimized", main.isMiniaturized)
        guard mini.isVisible && captions.isVisible && main.isMiniaturized else { throw Issue("visibility") }
        for (panel,name) in [(mini,"mini"),(captions,"captions")] {
            let view = panel.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"build/test/" + name + ".png"))
        }
        #if WHISPER
        s.turbo.installed = true
        s.recognizer = .turbo
        try await Task.sleep(for:.milliseconds(200))
        let launcher = mini.contentView!
        let image = launcher.bitmapImageRepForCachingDisplay(in:launcher.bounds)!
        launcher.cacheDisplay(in:launcher.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/turbo.png"))
        s.recognizer = .whisper
        s.turbo.installed = !AppLanguage.english
        #endif
        s.mode = 1
        for phase in ["収録中","一時停止中"] {
            s.phase = phase
            try await Task.sleep(for:.milliseconds(160))
            let view = mini.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            precondition(mini.frame.height == 58)
            let name = s.live ? "live" : "paused"
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/" + name + ".png"))
        }
        s.phase = ""
        s.restoreMain()
        s.overlay()
        try await Task.sleep(for:.milliseconds(600))
        guard !main.isMiniaturized && !mini.isVisible && !captions.isVisible else { throw Issue("restore") }
        print("Restore OK")
        for (tab,filename) in [(0,"transcript"),(2,"summary"),(1,"chat")] {
            s.tab = tab
            try await Task.sleep(for:.milliseconds(240))
            let view = main.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"build/test/" + filename + ".png"))
        }
        s.compact()
        s.openFromPanel(.configure)
        try await Task.sleep(for:.milliseconds(650))
        guard let sheet = main.attachedSheet, let content = sheet.contentView else { throw Issue("Missing setup sheet") }
        sheet.makeKeyAndOrderFront(nil)
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        try await Task.sleep(for:.milliseconds(400))
        func checkPopups(_ view:NSView) {
            if let button = view as? NSPopUpButton {
                print("Popup",button.title,button.frame,button.isHiddenOrHasHiddenAncestor)
                precondition(button.frame.width > 0 && !button.title.isEmpty)
            }
            view.needsDisplay = true
            view.subviews.forEach(checkPopups)
        }
        checkPopups(content)
        content.displayIfNeeded()
        try await Task.sleep(for:.milliseconds(200))
        let rep = content.bitmapImageRepForCachingDisplay(in:content.bounds)!
        content.cacheDisplay(in:content.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"build/test/details.png"))
        print("Detailed settings opened",content.bounds.size)
        s.language = "fr-FR"
        s.showCaptions = true
        await s.flush()
        let restored = Store(path:path,defaults:defaults)
        precondition(restored.mode == 0 && !restored.showCaptions && restored.language == "fr-FR")
        #if WHISPER
        precondition(restored.recognizer == .whisper)
        #endif
        defaults.set("invalid",forKey:"spokenLanguage")
        defaults.set("unknown",forKey:"speechEngine")
        let fallback = Store(path:path,defaults:defaults)
        precondition(fallback.recognizer == .apple && fallback.language == (AppLanguage.english ? "en-US" : "ja-JP"))
        print("Language and model restored, safe input defaults OK")
    }
}
