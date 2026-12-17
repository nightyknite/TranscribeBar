import SwiftUI

@main struct PanelCheck {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let s = Store(path:FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let main = NSWindow(contentRect:NSRect(x:80,y:80,width:1050,height:690),styleMask:[.titled,.miniaturizable],backing:.buffered,defer:false)
        main.contentView = NSHostingView(rootView:Main(s:s))
        main.orderFront(nil)
        try await Task.sleep(for:.milliseconds(300))
        guard s.mainWindow === main else { throw Issue("Window reference missing") }
        s.compact()
        s.overlay()
        try await Task.sleep(for:.milliseconds(800))
        guard let mini = s.mini, let captions = s.panel else { throw Issue("Panel missing") }
        print("visible",mini.isVisible,captions.isVisible,"minimized", main.isMiniaturized)
        guard mini.isVisible && captions.isVisible && main.isMiniaturized else { throw Issue("visibility") }
        for (panel,name) in [(mini,"mini"),(captions,"captions")] {
            let view = panel.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath:"build/test/" + name + ".png"))
        }
        s.mode = 1
        for phase in ["収録中","一時停止中"] {
            s.phase = phase
            try await Task.sleep(for:.milliseconds(160))
            let view = mini.contentView!
            let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:rep)
            let name = s.live ? "live" : "paused"
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/" + name + ".png"))
        }
        s.phase = ""
        s.restoreMain()
        s.overlay()
        try await Task.sleep(for:.milliseconds(600))
        guard !main.isMiniaturized && !mini.isVisible && !captions.isVisible else { throw Issue("restore") }
        print("Restore OK")
    }
}
