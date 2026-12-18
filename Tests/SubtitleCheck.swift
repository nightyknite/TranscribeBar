import SwiftUI

@main struct SubtitleCheck {
    @MainActor static func capture(_ view:NSView, _ name:String) throws {
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/" + name + ".png"))
    }
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "TranscribeBar.Check." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let root = FileManager.default.temporaryDirectory.appending(path:suite)
        defer { try? FileManager.default.removeItem(at:root) }
        let s = Store(path:root.appending(path:"meetings.json"))
        s.subtitle = CaptionStyle(defaults:defaults)
        await s.flush()
        let style = s.subtitle
        let sample = Line(source:"PC音声",seconds:4,text:"確認します。",translation:"Let me check.")
        let rows = [sample,Line(source:"メモ",seconds:6,text:"私的メモ"),Line(source:"引継ぎ",seconds:7,text:"宿題",origin:UUID())]
        let visible = SubtitleEntry.latest(lines:rows,drafts:[:],lastInput:"",limit:3)
        precondition(visible.count == 1 && visible.first?.parts(.both) == [sample.text,sample.translation])
        precondition(visible.first?.parts(.original) == [sample.text] && visible.first?.parts(.translation) == [sample.translation])
        let partial = SubtitleEntry.latest(lines:rows,drafts:["マイク":"最後","PC音声":"先"],lastInput:"マイク",limit:1)
        precondition(partial.count == 1 && partial[0].parts(.translation) == ["最後"])
        let canvas = SubtitleCanvas(frame:NSRect(x:0,y:0,width:200,height:200))
        let testText = NSAttributedString(string:"あいうえおかきくけこさしすせそなにぬねの最後",attributes:[.font:NSFont.systemFont(ofSize:20)])
        var previous = 0
        for n in [1,3,5] {
            canvas.update(testText,limit:n)
            let range = canvas.visibleGlyphs(width:90)
            precondition(range.length > previous && NSMaxRange(range) == testText.length)
            previous = range.length
        }
        print("Japanese wrapping, latest words, drafts, translations and note exclusion OK")
        s.overlay()
        guard let p = s.panel as? CaptionPanel else { throw Issue("Caption panel missing") }
        let area = p.screen!.visibleFrame
        p.setFrame(NSRect(x:area.minX+24,y:area.minY+30,width:520,height:230),display:true)
        try await Task.sleep(for:.milliseconds(200))
        style.limit = 1
        style.font = .bold
        style.color = .yellow
        style.size = 24
        style.opacity = 0.75
        style.background = 0.35
        s.draft["マイク"] = "折り返される長い発言でも、直近の言葉を画面に残します。ここが最後の一行です。"
        try await Task.sleep(for:.milliseconds(260))
        try capture(p.contentView!,"one")
        precondition(p.frame.height == style.height)
        s.clickThrough = true
        try await Task.sleep(for:.milliseconds(150))
        precondition(p.ignoresMouseEvents)
        try capture(p.contentView!,"through")
        s.clickThrough = false
        precondition(!p.ignoresMouseEvents)
        s.draft = [:]
        style.limit = 5
        style.color = .input
        style.font = .serif
        style.opacity = 1
        style.size = 20
        try await Task.sleep(for:.milliseconds(250))
        try capture(p.contentView!,"five")
        precondition(p.frame.height == style.height)
        style.limit = 0
        try await Task.sleep(for:.milliseconds(300))
        p.setFrame(NSRect(x:area.minX+20,y:area.minY+30,width:430,height:324),display:true)
        try await Task.sleep(for:.milliseconds(200))
        try capture(p.contentView!,"history")
        let settings = NSHostingView(rootView:CaptionSettings(s:s,style:style).background(Color.black))
        settings.setFrameSize(settings.fittingSize)
        let container = NSPanel(contentRect:settings.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        container.contentView = settings
        container.center()
        container.orderFront(nil)
        try await Task.sleep(for:.milliseconds(200))
        try capture(settings,"style")
        container.orderOut(nil)
        let previousFrame = p.frame
        s.clickThrough = true
        s.overlay()
        precondition(!s.clickThrough && s.panel == nil)
        s.subtitle = CaptionStyle(defaults:defaults)
        precondition(s.subtitle.limit == 0 && s.subtitle.size == 20 && s.subtitle.color == .input && s.subtitle.background == 0.35)
        s.overlay()
        try await Task.sleep(for:.milliseconds(200))
        guard let restored = s.panel else { throw Issue("Reopen failed") }
        print("Frame",previousFrame,restored.frame)
        precondition(restored.frame == previousFrame && !restored.ignoresMouseEvents)
        s.resetCaptionFrame()
        precondition(restored.frame.width == min(area.width,690) && area.contains(restored.frame))
        s.overlay()
        let outside = NSRect(x:-5500,y:4200,width:9000,height:4000)
        let screen = NSRect(x:-1200,y:0,width:1200,height:900)
        precondition(CaptionPanel.fitted(outside,to:screen,minimum:NSSize(width:430,height:120)) == screen)
        print("Frame persistence, reset, screen bounds, styles and click-through OK")
    }
}
