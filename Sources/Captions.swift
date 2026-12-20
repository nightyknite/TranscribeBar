import SwiftUI

enum SubtitleColor: String, CaseIterable {
    case white = "白", yellow = "黄", mint = "ミント", cyan = "水色", input = "入力別"
    func ink(_ source: String) -> NSColor {
        switch self {
        case .white: return .white
        case .yellow: return .init(srgbRed:1,green:0.89,blue:0.38,alpha:1)
        case .mint: return .init(srgbRed:0.43,green:0.97,blue:0.79,alpha:1)
        case .cyan: return .init(srgbRed:0.52,green:0.85,blue:1,alpha:1)
        case .input: return (source == "マイク" ? Self.mint : Self.cyan).ink(source)
        }
    }
}

enum SubtitleFont: String, CaseIterable {
    case standard = "標準", bold = "太字", rounded = "ラウンド", serif = "明朝"
    func font(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize:size, weight:self == .bold ? .bold : .medium)
        if self == .serif { return NSFont(name:"HiraMinProN-W3",size:size) ?? base }
        if self == .rounded, let desc = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor:desc,size:size) ?? base
        }
        return base
    }
}

enum SubtitleLanguage: String, CaseIterable {
    case both = "原文＋訳文", original = "原文", translation = "訳文優先"
}

@Observable final class CaptionStyle {
    let defaults: UserDefaults
    var background: Double { didSet { defaults.set(background,forKey:"subtitleOpacity") } }
    var opacity: Double { didSet { defaults.set(opacity,forKey:"subtitleInkOpacity") } }
    var size: Double { didSet { defaults.set(size,forKey:"subtitleSize") } }
    var limit: Int { didSet { defaults.set(limit,forKey:"subtitleLines") } }
    var color: SubtitleColor { didSet { defaults.set(color.rawValue,forKey:"subtitleColor") } }
    var font: SubtitleFont { didSet { defaults.set(font.rawValue,forKey:"subtitleFont") } }
    var language: SubtitleLanguage { didSet { defaults.set(language.rawValue,forKey:"subtitleLanguage") } }
    var height: CGFloat { limit == 0 ? 290 : ceil(68 + Double(limit) * (size * 1.55 + 4)) }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        background = min(1,max(0,defaults.object(forKey:"subtitleOpacity") as? Double ?? 0.72))
        opacity = min(1,max(0.2,defaults.object(forKey:"subtitleInkOpacity") as? Double ?? 1))
        size = min(36,max(13,defaults.object(forKey:"subtitleSize") as? Double ?? 18))
        let count = defaults.object(forKey:"subtitleLines") as? Int ?? 3
        limit = [0,1,3,5].contains(count) ? count : 3
        color = SubtitleColor(rawValue:defaults.string(forKey:"subtitleColor") ?? "") ?? .white
        font = SubtitleFont(rawValue:defaults.string(forKey:"subtitleFont") ?? "") ?? .standard
        language = SubtitleLanguage(rawValue:defaults.string(forKey:"subtitleLanguage") ?? "") ?? .both
    }
    func reset() {
        background = 0.72
        opacity = 1
        size = 18
        limit = 3
        color = .white
        font = .standard
        language = .both
    }
}

final class CaptionPanel: NSPanel, NSWindowDelegate {
    private var style: CaptionStyle?
    private let frameKey = "subtitleFrame"
    private var minimumHeight: CGFloat {
        guard let style else { return 100 }
        return style.limit == 0 ? 155 : style.height
    }

    static func fitted(_ frame: NSRect, to area: NSRect, minimum: NSSize) -> NSRect {
        let w = min(area.width,max(minimum.width,frame.width))
        let h = min(area.height,max(minimum.height,frame.height))
        return NSRect(x:max(area.minX,min(area.maxX-w,frame.minX)),
                      y:max(area.minY,min(area.maxY-h,frame.minY)),width:w,height:h)
    }

    func configure(style: CaptionStyle, initial: NSRect) {
        self.style = style
        minSize = NSSize(width:430,height:minimumHeight)
        var rect = initial
        if let string = style.defaults.string(forKey:frameKey) {
            let saved = NSRectFromString(string)
            if saved.width > 0, saved.height > 0, NSScreen.screens.contains(where:{ $0.visibleFrame.contains(NSPoint(x:saved.midX,y:saved.midY)) }) {
                rect = saved
            }
        }
        fit(rect)
        delegate = self
        NotificationCenter.default.addObserver(self, selector:#selector(screensChanged),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
    }

    private func fit(_ rect: NSRect) {
        let center = NSPoint(x:rect.midX,y:rect.midY)
        guard let area = (NSScreen.screens.first { $0.visibleFrame.contains(center) } ?? screen ?? NSScreen.main)?.visibleFrame else { return }
        setFrame(Self.fitted(rect,to:area,minimum:minSize),display:true)
    }

    func adjustHeight() {
        guard let style else { return }
        minSize.height = minimumHeight
        var rect = frame
        rect.size.height = style.height
        fit(rect)
        remember()
    }
    func restore(in area: NSRect) {
        guard let style, !area.isEmpty else { return }
        fit(NSRect(x:area.midX-345,y:area.minY+55,width:690,height:style.height))
        remember()
    }
    @objc private func screensChanged() { if isVisible { fit(frame) } }
    func remember() { style?.defaults.set(NSStringFromRect(frame),forKey:frameKey) }
    func windowDidMove(_ notification: Notification) { remember() }
    func windowDidResize(_ notification: Notification) { remember() }
}

struct SubtitleEntry: Identifiable, Equatable {
    let id: String
    let source: String
    let text: String
    let translation: String
    var speaker: String? = nil

    static func latest(lines:[Line], drafts:[String:String], lastInput:String, limit:Int) -> [Self] {
        // Look past notes and carried tasks, without scanning the whole meeting each time.
        var result = [Self]()
        for row in lines.reversed() where row.origin == nil && row.source != "メモ" {
            result.append(Self(id:row.id.uuidString,source:row.source,text:row.text,translation:row.translation,speaker:row.speakerName))
            if result.count >= limit { break }
        }
        result.reverse()
        let pending = drafts.keys.sorted().filter { $0 != lastInput } + [lastInput]
        for key in pending {
            if let text = drafts[key], !text.isEmpty {
                result.append(Self(id:key,source:key,text:text,translation:""))
            }
        }
        return result.count > limit ? Array(result.suffix(limit)) : result
    }

    func parts(_ mode: SubtitleLanguage) -> [String] {
        if translation.isEmpty || mode == .original { return [text] }
        return mode == .translation ? [translation] : [text, translation]
    }

    func styled(_ style: CaptionStyle) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let body = parts(style.language)
        let string = NSMutableAttributedString(string:(speaker ?? ui(source)) + "  ", attributes:[
            .foregroundColor:SubtitleColor.input.ink(source),
            .font:NSFont.systemFont(ofSize:max(11,style.size * 0.68),weight:.bold)])
        for (index,text) in body.enumerated() {
            string.append(NSAttributedString(string:(index == 0 ? "" : "\n") + text,attributes:[
                .font:style.font.font(style.size),
                .foregroundColor:style.color.ink(source).withAlphaComponent(index == 0 ? 1 : 0.86)]))
        }
        string.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:string.length))
        return string
    }
}

// TextKit measures actual line fragments, including Japanese wrapping. Draw the
// tail instead of truncating the newest words of an in-progress utterance.
final class SubtitleCanvas: NSView {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer(size:NSSize(width:1,height:CGFloat.greatestFiniteMagnitude))
    private var limit = 3
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override init(frame: NSRect) {
        super.init(frame:frame)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) is unavailable") }

    func update(_ text:NSAttributedString, limit:Int) {
        self.limit = limit
        storage.setAttributedString(text)
        setAccessibilityLabel(text.string)
        needsDisplay = true
    }
    func visibleGlyphs(width:CGFloat) -> NSRange {
        container.containerSize.width = max(1,width)
        layout.ensureLayout(for:container)
        let total = layout.numberOfGlyphs
        var start = total
        for _ in 0..<limit where start > 0 {
            var range = NSRange()
            _ = layout.lineFragmentRect(forGlyphAt:start-1,effectiveRange:&range)
            start = range.location
        }
        return NSRange(location:start,length:total-start)
    }
    override func draw(_ dirtyRect:NSRect) {
        let glyphs = visibleGlyphs(width:bounds.width)
        guard glyphs.length > 0 else { return }
        let rect = layout.boundingRect(forGlyphRange:glyphs,in:container)
        layout.drawGlyphs(forGlyphRange:glyphs,at:NSPoint(x:0,y:floor(bounds.midY-rect.midY)))
    }
    override func setFrameSize(_ newSize:NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
}

struct LastLines: NSViewRepresentable {
    let entries: [SubtitleEntry]
    let style: CaptionStyle
    func makeNSView(context:Context) -> SubtitleCanvas { SubtitleCanvas(frame:.zero) }
    func updateNSView(_ view:SubtitleCanvas,context:Context) {
        let text = NSMutableAttributedString()
        for entry in entries {
            if text.length > 0 { text.append(NSAttributedString(string:"\n")) }
            text.append(entry.styled(style))
        }
        view.update(text,limit:style.limit)
    }
}

struct Caption: View {
    @Bindable var s: Store
    @State private var settings = false
    @State private var follow = true
    var body: some View {
        @Bindable var style = s.subtitle
        let history = style.limit == 0
        let entries = SubtitleEntry.latest(lines:history ? [] : s.current.lines,drafts:s.draft,lastInput:s.lastInput,
                                           limit:history ? 2 : style.limit)
        VStack(spacing:8) {
            if !s.clickThrough {
                HStack(spacing:10) {
                    Image(systemName:"captions.bubble.fill").foregroundStyle(.mint)
                    ViewThatFits(in:.horizontal) {
                        Text(s.current.demo ? ui("字幕プレビュー") : s.paused ? ui("一時停止中") : ui("ライブ字幕")).fixedSize()
                        Text(s.current.demo ? ui("見本") : s.paused ? ui("停止") : ui("字幕")).fixedSize()
                    }.font(.headline)
                    Spacer(minLength:0)
                    Picker(ui("字幕の行数"),selection:$style.limit) {
                        ForEach([1,3,5],id:\.self) { n in Text((AppLanguage.english ? "\(n) lines" : "\(n)行")).tag(n) }
                        Text(ui("履歴")).tag(0)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:180)
                    if history {
                        Button { follow.toggle() } label: {
                            Image(systemName:follow ? "arrow.down.circle.fill" : "arrow.down.circle")
                                .foregroundStyle(follow ? Color.mint : .white)
                        }.help(follow ? ui("自動追従を停止") : ui("最新の発言に戻る"))
                    }
                    Button { settings.toggle() } label: { Image(systemName:"slider.horizontal.3") }
                        .help(ui("字幕の設定")).accessibilityLabel(ui("字幕の設定"))
                        .popover(isPresented:$settings) { CaptionSettings(s:s,style:style) }
                    Button { s.clickThrough = true } label: { Image(systemName:"cursorarrow.rays") }
                        .help(ui("クリック透過をオンにする（メニューバーから解除）")).accessibilityLabel(ui("クリック透過"))
                    Button { s.overlay() } label: { Image(systemName:"xmark.circle.fill").font(.title3) }
                        .accessibilityLabel(ui("字幕を閉じる"))
                }.buttonStyle(.plain).padding(.horizontal,4).frame(height:28)
                    .background(Color.black.opacity(max(0,0.6-style.background)),in:RoundedRectangle(cornerRadius:8))
            }
            Group {
                if entries.isEmpty && (!history || !s.current.lines.contains(where: { $0.origin == nil && $0.source != "メモ" })) { Text(s.paused ? ui("再開すると字幕が表示されます") : ui("音声を待っています…")) }
                else if history { historyView(entries) }
                else { LastLines(entries:entries,style:style) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                .opacity(style.opacity).shadow(color:.black.opacity(0.9),radius:1.5,y:1)
        }
        .foregroundStyle(.white).padding(.horizontal,16).padding(.vertical,12)
        .background(Color.black.opacity(style.background),in:RoundedRectangle(cornerRadius:16))
        .onChange(of:style.height) { (s.panel as? CaptionPanel)?.adjustHeight() }
        .onChange(of:s.clickThrough) { if s.clickThrough { settings = false; follow = true } }
    }

    func historyView(_ entries:[SubtitleEntry]) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) {
                    ForEach(s.current.lines) { line in
                        if line.origin == nil && line.source != "メモ" {
                            let item = SubtitleEntry(id:line.id.uuidString,source:line.source,text:line.text,translation:line.translation,speaker:line.speakerName)
                            Text(AttributedString(item.styled(s.subtitle))).textSelection(.enabled)
                        }
                    }
                    ForEach(entries) { item in
                        Text(AttributedString(item.styled(s.subtitle))).textSelection(.enabled)
                    }
                    Color.clear.frame(height:1).id("bottom")
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.defaultScrollAnchor(.bottom)
                .onChange(of:s.current.lines.count) { if follow { reader.scrollTo("bottom") } }
                .onChange(of:entries.last) { if follow { reader.scrollTo("bottom") } }
                .onChange(of:s.translating) { if follow { reader.scrollTo("bottom") } }
                .onChange(of:follow) { if follow { reader.scrollTo("bottom") } }
        }
    }
}

struct CaptionSettings: View {
    let s: Store
    @Bindable var style: CaptionStyle
    var body: some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Label(ui("字幕の設定"),systemImage:"captions.bubble").font(.headline)
                Spacer()
                Button(ui("初期設定に戻す")) { style.reset() }.buttonStyle(.link)
            }
            slider(ui("背景の濃さ"),$style.background,0...1,0.01)
            slider(ui("文字の濃さ"),$style.opacity,0.2...1,0.01)
            slider(ui("文字サイズ"),$style.size,13...36,1)
            Picker(ui("書体"),selection:$style.font) {
                ForEach(SubtitleFont.allCases,id:\.self) { item in Text(ui(item.rawValue)).tag(item) }
            }.pickerStyle(.segmented)
            HStack {
                Text(ui("文字色"))
                Spacer()
                ForEach(SubtitleColor.allCases,id:\.self) { shade in
                    Button { style.color = shade } label: {
                        Group {
                            if shade == .input { Text(ui("入力別")).font(.caption.bold()).padding(.horizontal,6) }
                            else { Circle().fill(Color(nsColor:shade.ink(""))).frame(width:18,height:18) }
                        }.frame(minWidth:26,minHeight:26)
                            .overlay(Capsule().stroke(style.color == shade ? Color.mint : Color.clear,lineWidth:2))
                    }.buttonStyle(.plain).help(ui(shade.rawValue)).accessibilityLabel(ui(shade.rawValue))
                }
            }
            Picker(ui("翻訳"),selection:$style.language) {
                ForEach(SubtitleLanguage.allCases,id:\.self) { item in Text(ui(item.rawValue)).tag(item) }
            }.pickerStyle(.segmented)
            Divider()
            Button(ui("字幕の位置とサイズをリセット")) { s.resetCaptionFrame() }
            Text(ui("クリック透過はメニューバーの「字幕をクリック透過」から解除できます。"))
                .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal:false,vertical:true)
        }.padding(18).frame(width:340).preferredColorScheme(.dark).tint(.mint)
    }
    func slider(_ title:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double) -> some View {
        HStack {
            Text(title).frame(width:72,alignment:.leading)
            Group {
                if step == 1 { Slider(value:value,in:range,step:1) }
                else { Slider(value:value,in:range) }
            }.accessibilityLabel(title)
            Text(step == 1 ? "\(Int(value.wrappedValue)) pt" : "\(Int((value.wrappedValue*100).rounded()))%")
                .monospacedDigit().frame(width:48,alignment:.trailing)
        }
    }
}
