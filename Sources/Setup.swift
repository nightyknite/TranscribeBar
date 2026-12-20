import SwiftUI
import AVFoundation
import CoreGraphics

extension AudioAccess {
    var icon:String { self == .microphone ? "mic.fill" : "speaker.wave.2.fill" }
    var explanation:String {
        self == .microphone ? ui("対面の会話や自分の声を拾います。") : ui("会議アプリや動画の再生音を拾います。通知音も含まれます。")
    }
    var settings:String { self == .microphone ? "Privacy_Microphone" : "Privacy_ScreenCapture" }
    @MainActor @discardableResult func openSettings() -> Bool {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?" + settings)!)
    }
    func needed(_ mode:Int) -> Bool { mode == 1 || (self == .microphone ? mode == 0 : mode == 2) }

    enum Status: String {
        case ready = "許可済み", pending = "未確認", blocked = "要設定", restricted = "制限あり"
    }
    func status() -> Status {
        switch self {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for:.audio) {
            case .authorized: return .ready
            case .denied: return .blocked
            case .restricted: return .restricted
            default: return .pending
            }
        case .system:
            // A negative preflight does not distinguish refusal from a first request.
            return CGPreflightScreenCaptureAccess() ? .ready : .pending
        }
    }
    func request() async -> Bool {
        switch self {
        case .microphone: return await AVCaptureDevice.requestAccess(for:.audio)
        case .system: return CGRequestScreenCaptureAccess()
        }
    }
}

struct StartPreferences {
    let defaults:UserDefaults
    var shouldPresent:Bool { !defaults.bool(forKey:"guideCompleted") }
    var mode:Int {
        let value = defaults.integer(forKey:"defaultAudioInput")
        return (0...2).contains(value) ? value : 0
    }
    func finish(_ choice:Int?) {
        if let choice, (0...2).contains(choice) { defaults.set(choice,forKey:"defaultAudioInput") }
        defaults.set(true,forKey:"guideCompleted")
    }
}

struct AppMark:View {
    var size:CGFloat
    private static let artwork = Bundle.main.url(forResource:"TranscribeBar",withExtension:"icns").flatMap { NSImage(contentsOf:$0) }
    var body: some View {
        if let icon = Self.artwork {
            Image(nsImage:icon).resizable().frame(width:size,height:size)
        } else {
            Image(systemName:"waveform").font(.system(size:size*0.5,weight:.bold)).foregroundStyle(.white)
                .frame(width:size*0.8,height:size*0.8).background(pine,in:RoundedRectangle(cornerRadius:size*0.2))
        }
    }
}

struct SetupGuide:View {
    @State var mode:Int
    let finish:(Int?)->Void
    @State private var requesting:AudioAccess?
    @State private var access = [AudioAccess:AudioAccess.Status]()
    @State private var message = ""
    // Inject a read-only snapshot for visual tests, with no access to system prompts.
    var preview:[AudioAccess:AudioAccess.Status]? = nil

    private func refresh() {
        for item in AudioAccess.allCases where item.needed(mode) {
            if let preview { access[item] = preview[item] ?? .pending }
            else { access[item] = item.status() }
        }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                AppMark(size:72)
                VStack(alignment:.leading,spacing:5) {
                    Text(ui("TranscribeBar を始める")).font(.system(size:23,weight:.bold))
                    Text(ui("会議にBotを招待せず、このMacで文字起こしします。")).foregroundStyle(sub)
                    Text(ui("この画面では収録を開始しません。")).foregroundStyle(pine).font(.callout)
                }
            }
            VStack(alignment:.leading,spacing:10) {
                Text(ui("起動時に使う音声")).font(.headline)
                Picker(ui("入力元"),selection:$mode) {
                    Text(ui("マイク")).tag(0)
                    Text(ui("マイク ＋ PC音声")).tag(1)
                    Text(ui("PC音声")).tag(2)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                    .disabled(requesting != nil)
            }
            VStack(alignment:.leading,spacing:14) {
                ForEach(AudioAccess.allCases,id:\.self) { item in
                    permission(item)
                    if item == .microphone { Divider() }
                }
            }.padding(16).background(mist,in:RoundedRectangle(cornerRadius:14))
            VStack(alignment:.leading,spacing:8) {
                Label(ui("収録前に参加者の同意を得てください。"),systemImage:"person.2").bold()
                Text(ui("ミニパネルの「文字起こしを開始」で収録できます。終了は「終了」またはメニューバーから操作できます。初回は認識モデルを取得することがあります。音声は保存せず、文字起こしはこのMacに保存します。"))
                Text(ui("録音ファイルの読み込みやサンプルの確認には、どちらの許可も不要です。"))
            }.foregroundStyle(sub).font(.callout).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            if !message.isEmpty {
                Text(message).foregroundStyle(.orange).font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            Divider()
            HStack {
                Button(ui("あとで設定")) { finish(nil) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(ui("状態を更新"),systemImage:"arrow.clockwise") { refresh() }.buttonStyle(.link)
                Button(ui("設定を保存して開く")) { finish(mode) }.buttonStyle(Solid()).keyboardShortcut(.defaultAction)
            }.disabled(requesting != nil)
        }.padding(24).frame(width:600).background(.white).foregroundStyle(ink).tint(pine)
        .onChange(of:mode,initial:true) { message = ""; refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func permission(_ item:AudioAccess) -> some View {
        let needed = item.needed(mode)
        let status = access[item] ?? .pending
        return HStack(spacing:12) {
            Image(systemName:item.icon).font(.title3).foregroundStyle(needed ? pine : sub)
                .frame(width:36,height:36).background(.white,in:Circle())
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:8) {
                    Text(ui(item.rawValue)).font(.headline)
                    Text(needed ? ui(status.rawValue) : ui("今回不要")).font(.caption.bold())
                        .foregroundStyle(needed && status == .ready ? pine : sub)
                        .padding(.horizontal,7).padding(.vertical,3).background(.white,in:Capsule())
                }
                Text(item.explanation).font(.callout).foregroundStyle(sub).fixedSize(horizontal:false,vertical:true)
                if item == .system && needed {
                    Text(ui("「画面とシステムオーディオの収録」の許可が必要です。画面の映像は保存しません。"))
                        .font(.caption).foregroundStyle(sub).fixedSize(horizontal:false,vertical:true)
                }
            }
            Spacer()
            if needed {
                VStack(spacing:8) {
                    if requesting == item { ProgressView().controlSize(.small) }
                    else if status == .pending {
                        Button(ui("許可をリクエスト")) {
                            guard preview == nil else { return }
                            requesting = item
                            Task {
                                let ok = await item.request()
                                requesting = nil
                                refresh()
                                message = ok ? "" : ui("システム設定でTranscribeBarを許可してください。設定後はアプリの再起動が必要な場合があります。")
                            }
                        }.disabled(requesting != nil)
                    }
                    Button(ui("システム設定を開く")) {
                        guard preview == nil else { return }
                        if !item.openSettings() {
                            message = ui("システム設定の「プライバシーとセキュリティ」から権限を確認してください。")
                        }
                    }.buttonStyle(.link).font(.callout).disabled(requesting != nil)
                }
            }
        }
    }
}
