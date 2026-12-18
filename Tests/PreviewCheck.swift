import SwiftUI

@main struct PreviewCheck {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        var meeting = Meeting.example
        meeting.lines[0].speaker = "サンプル担当"
        meeting.lines[1].text = "進捗は順調です。確認結果を sample@example.com に送ります。"
        let view = NSHostingView(rootView:AIExportSheet(meeting:meeting).background(Color.white).foregroundStyle(ink).tint(pine).preferredColorScheme(.light))
        view.setFrameSize(view.fittingSize)
        let window = NSWindow(contentRect:view.bounds,styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = view
        window.center()
        window.orderFront(nil)
        try await Task.sleep(for:.milliseconds(750))
        let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:rep)
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/test/ai-preview.png"))
        func preview(_ node:NSView) -> NSTextView? {
            if let text = node as? NSTextView, !text.isEditable { return text }
            for child in node.subviews { if let found = preview(child) { return found } }
            return nil
        }
        let expected = try meeting.aiExport(AIOptions())
        guard let text = preview(view), text.string == expected.content else { throw Issue("Preview did not match export") }
        print("Displayed preview matches masked export")
    }
}
