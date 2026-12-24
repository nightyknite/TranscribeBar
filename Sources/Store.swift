import SwiftUI
import Translation

let languages = ["ja-JP":ui("日本語"),"en-US":ui("英語"),"ko-KR":ui("韓国語"),"zh-CN":ui("中国語"),"fr-FR":ui("フランス語"),"de-DE":ui("ドイツ語"),"es-ES":ui("スペイン語")]

@Observable @MainActor final class Store {
    private(set) var meetings = [Meeting]()
    var selected = UUID()
    var index: Int { meetings.firstIndex { $0.id == selected } ?? 0 }
    var current: Meeting { meetings[index] }
    var phase = ""
    var busy: Bool { !phase.isEmpty }
    var started = Date()
    var mode = 0
    var language = AppLanguage.english ? "en-US" : "ja-JP" {
        didSet { preferences.set(language,forKey:"spokenLanguage") }
    }
    var target = ""
    var error = "" { didSet { errorAccess = nil } }
    private(set) var errorAccess:AudioAccess?
    private func captureError(_ failure:Error, interrupted:Bool = false) {
        let denied = AudioAccess.denied(failure)
        let prefix = interrupted ? ui("音声入力が中断しました。入力を確認して再開してください。\n") : ""
        error = prefix + (denied?.localizedDescription ?? failure.localizedDescription)
        errorAccess = denied
    }
    var draft = [String:String]()
    var caption = ""
    var translated = ""
    private let preferences: UserDefaults
    var ai = MeetingAI()
    var automaticTitles: Bool {
        didSet {
            preferences.set(automaticTitles,forKey:"automaticMeetingTitles")
            if !automaticTitles { cancelTitles() }
        }
    }
    private var unnamedRecording: UUID?
    private var titleJobs = [UUID:Task<Void,Never>]()
    var generatingTitle: Bool { titleJobs[selected] != nil }

    private func cancelTitles() {
        for job in titleJobs.values { job.cancel() }
        titleJobs.removeAll()
    }
    func setAI(model: String?) {
        guard !aiBusy, ai.ollama?.model != model else { return }
        cancelTitles()
        for id in Array(summaryJobs.keys) { cancelSummary(id) }
        summaryProblems.removeAll()
        summarizedThrough.removeAll()
        checkpoint = nil
        preferences.set(model,forKey:"localOllamaModel")
        ai = MeetingAI(ollama:model.map { Ollama($0) })
    }
    var aiAvailable: Bool { ai.available() }
    private var answering: UUID?
    var aiBusy: Bool { answering != nil }
    var answeringHere: Bool { answering == selected }
    struct ChatFailure {
        let question: String
        let reason: String
    }
    private var chatFailures = [UUID: ChatFailure]()
    private var summaryProblems = [UUID: AIProblem]()
    var chatFailure: ChatFailure? { chatFailures[selected] }
    var summaryProblem: AIProblem? { summaryProblems[selected] }
    var focus: UUID?
    var chatFocus:Int?
    var libraryJump = 0
    var tab = 0
    var panel: NSPanel?
    var subtitle = CaptionStyle()
    var clickThrough = false {
        didSet { panel?.ignoresMouseEvents = clickThrough }
    }
    var lastInput = ""
    var options = RecognitionOptions()
    var modelLocation = SpeakerModel.location
    private var glossary = Glossary()
    private var voices: VoiceGroups?
    private struct VoiceKey: Hashable {
        let source: String
        let voice: String
    }
    private var aliases = [VoiceKey:String]()
    enum PanelAction { case settings, load, configure }
    var panelAction: PanelAction?
    var openedLauncher = false
    var mini: NSPanel?
    weak var mainWindow: NSWindow?
    var showCaptions = false
    var levels = [String:Double]()
    var live: Bool { phase == "収録中" }
    var paused: Bool { phase == "一時停止中" }
    var recording: Bool { live || paused }
    var elapsed: Double { live ? max(0, Date().timeIntervalSince(started)) : recorded }
    private var recorded = 0.0
    private var capture: CaptureSession?
    private var segment = UUID()
    private var startup: Task<Void,Error>?
    var preparing: Bool { startup != nil }
    var recognizer = SpeechEngine.apple {
        didSet { preferences.set(recognizer.rawValue,forKey:"speechEngine") }
    }
    #if WHISPER
    let turbo = TurboDownload()
    var availableEngines: [SpeechEngine] {
        SpeechEngine.allCases.filter { $0 != .turbo || turbo.installed }
    }
    #endif
    var makeCapture: ((@escaping CaptureFailure) -> CaptureSession)?
    private func newSession(_ failure: @escaping CaptureFailure) -> CaptureSession {
        makeCapture?(failure) ?? Capture(recognizer: recognizer, whisperPrompt: glossary.whisperPrompt,
            wantsPreview: { [weak self] in self?.live == true && self?.panel != nil }, failure)
    }
    func cancelStartup() { startup?.cancel() }

    var settingUp = false
    var shortcuts = Shortcuts()
    var canQuickStart: Bool {
        !quitting && saveFailure.isEmpty && !busy && !settingUp && !checking && error.isEmpty && mainWindow?.attachedSheet == nil && NSApp?.modalWindow == nil
    }
    var inputName: String { mode == 0 ? ui("マイク") : mode == 1 ? ui("マイク＋PC音声") : ui("PC音声") }
    private var checkJob: Task<Void,Never>?
    var checking: Bool { checkJob != nil }
    var checkMessage = "" { didSet { checkAccess = nil } }
    private(set) var checkAccess:AudioAccess?
    private func checkFailed(_ failure:Error) {
        let denied = AudioAccess.denied(failure)
        checkMessage = denied.map { ui($0.rawValue) + ui("の収録許可が必要です。") } ?? failure.localizedDescription
        checkAccess = denied
    }
    func checkInput() {
        guard !quitting, !busy, !checking else { return }
        levels = [:]
        checkMessage = ui("準備中…")
        let token = UUID()
        segment = token
        let probe = newSession { [weak self] failure in
            guard let self, self.segment == token else { return }
            self.checkFailed(failure)
            self.cancelCheck()
        }
        checkJob = Task { [mode, language] in
            do {
                try Task.checkCancellation()
                try await probe.start(mode: mode, language: language, voices:nil, receive: nil, meter: { [weak self] key, level in
                    if self?.segment == token { self?.levels[key] = level }
                }, status: { [weak self] status in
                    if self?.segment == token { self?.checkMessage = status }
                })
                try Task.checkCancellation()
                checkMessage = ui("音量を確認中…")
                try await Task.sleep(for: .seconds(15))
                checkMessage = ui("確認が終了しました")
            } catch {
                if !Task.isCancelled { checkFailed(error) }
            }
            segment = UUID()
            await probe.stop(discard: true)
            levels = [:]
            checkJob = nil
        }
    }
    func cancelCheck() { checkJob?.cancel() }
    func endCheck() async {
        cancelCheck()
        await checkJob?.value
        checkMessage = ""
    }
    private var importJob: Task<Void,Never>?
    var importing: Bool { importJob != nil }
    func cancelImport() { importJob?.cancel() }
    private var translation: TranslationSession?
    private var translationQueue: Task<Void,Never>?
    private static let summaryInterval = 6
    private var summaryJobs = [UUID:Task<Void,Never>]()
    private var summarizedThrough = [UUID:Int]()
    // One rollback point for the active recording. Never retain the transcript
    // or persist this intermediate result in the meeting history.
    private struct SummaryCheckpoint {
        let meeting: UUID
        let count: Int
        let result: LocalSummary.Result
    }
    @ObservationIgnored private var checkpoint: SummaryCheckpoint?
    private var summaryTarget = [UUID:Int]()
    private var queuedSummary = Set<UUID>()
    var summarizing: Bool { summaryJobs[selected] != nil }
    var translating = 0
    private var history: History?
    private(set) var recovered = Set<UUID>()
    private(set) var saveFailure = ""
    @ObservationIgnored private var pending = [History.Change]()
    private var writer: Task<Void,Never>?
    var saving: Bool { writer != nil }
    var storageAvailable: Bool { history != nil }
    var hasUnsavedChanges: Bool { saving || !pending.isEmpty }
    var quitting = false {
        didSet {
            if quitting {
                cancelTitles()
                for id in Array(summaryJobs.keys) { cancelSummary(id) }
            }
        }
    }

    init(path: URL = URL.applicationSupportDirectory.appending(path: "JotBaton/meetings.json"), defaults: UserDefaults = .standard) {
        preferences = defaults
        automaticTitles = defaults.object(forKey:"automaticMeetingTitles") as? Bool ?? true
        if let saved = defaults.string(forKey:"spokenLanguage"), languages[saved] != nil {
            language = saved
        }
        #if WHISPER
        if let saved = defaults.string(forKey:"speechEngine"),
           let engine = SpeechEngine(rawValue:saved), availableEngines.contains(engine) {
            recognizer = engine
        }
        #endif
        if let model = defaults.string(forKey:"localOllamaModel"), !model.isEmpty {
            ai = MeetingAI(ollama:Ollama(model))
        }
        do {
            let db = try History(legacy:path)
            (meetings,recovered) = try db.load()
            history = db
        } catch {
            saveFailure = ui("履歴を開けません。上書き防止のため保存を停止しました。")
            self.error = saveFailure + "\n" + error.localizedDescription
        }
        if meetings.isEmpty {
            meetings = [.example]
            if storageAvailable { enqueue(.create(meetings[0],open:false)) }
        }
        selected = meetings.first(where: { recovered.contains($0.id) })?.id ?? meetings[0].id
    }

    private func enqueue(_ change: History.Change) {
        guard storageAvailable else { return }
        pending.append(change)
        if saveFailure.isEmpty { retrySave() }
    }
    func retrySave() {
        guard let history, writer == nil, !pending.isEmpty else { return }
        saveFailure = ""
        writer = Task {
            defer { writer = nil }
            while !pending.isEmpty {
                let batch = Array(pending.prefix(128))
                do {
                    try await history.write(batch)
                    pending.removeFirst(batch.count)
                } catch {
                    saveFailure = ui("未保存の変更があります。空き容量と保存先を確認してください。")
                    self.error = saveFailure + "\n" + error.localizedDescription
                    return // Keep the failed transaction and all later changes in order.
                }
            }
        }
    }
    func flush() async {
        while let job = writer { await job.value }
    }
    func acknowledge(_ id: UUID) {
        recovered.remove(id)
        enqueue(.finish(id))
    }
    private func saveHeader(_ i: Int) {
        var header = meetings[i]
        header.lines = []
        enqueue(.header(header))
    }
    func rename(_ title: String) {
        if unnamedRecording == selected { unnamedRecording = nil }
        titleJobs.removeValue(forKey:selected)?.cancel()
        meetings[index].title = title
        saveHeader(index)
    }
    func organize(_ id:UUID, folder:String, tags:String) {
        guard let i = meetings.firstIndex(where:{ $0.id == id }) else { return }
        let name = folder.trimmingCharacters(in:.whitespacesAndNewlines)
        let labels = LibraryFilter.parseTags(tags)
        meetings[i].folder = name.isEmpty ? nil : name
        meetings[i].tags = labels.isEmpty ? nil : labels
        saveHeader(i)
    }
    func addMeeting(_ meeting: Meeting, open: Bool = false) {
        meetings.insert(meeting,at:0)
        enqueue(.create(meeting,open:open))
    }
    private func deleteCurrent() {
        if unnamedRecording == current.id { unnamedRecording = nil }
        titleJobs.removeValue(forKey:current.id)?.cancel()
        chatFailures[current.id] = nil
        summaryProblems[current.id] = nil
        recovered.remove(current.id)
        enqueue(.delete(current.id))
        meetings.remove(at:index)
    }
    func insertLines(_ lines: [Line], at position: Int) {
        guard !lines.isEmpty else { return }
        let id = selected
        let restart = position < (summaryTarget[id] ?? 0)
        if restart { cancelSummary(id) }
        if let base = checkpoint, base.meeting == id, position < base.count { checkpoint = nil }
        if position < (summarizedThrough[id] ?? 0) { summarizedThrough[id] = nil }
        meetings[index].lines.insert(contentsOf:lines,at:position)
        enqueue(.insert(id,lines,at:position))
        if restart { summarize() }
    }
    func changeLine(_ id: UUID, in meeting: UUID? = nil, _ edit: (inout Line) -> Void) {
        guard let i = meetings.firstIndex(where: { $0.id == (meeting ?? selected) }),
              let j = meetings[i].lines.lastIndex(where: { $0.id == id }) else { return }
        let oldText = meetings[i].lines[j].text
        edit(&meetings[i].lines[j])
        let line = meetings[i].lines[j]
        enqueue(.edit(meetings[i].id,line))
        if oldText != line.text {
            invalidateSummary(meetings[i].id)
            meetings[i].summary = ""
            meetings[i].summaryQuotes = nil
            saveHeader(i)
            if selected == meetings[i].id {
                summaryProblems[selected] = nil
                summarize()
            }
        }
    }
    func setSpeaker(_ line:Line, name:String, group:Bool, includeIndividual:Bool = false) {
        let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let label = trimmed.isEmpty ? nil : String(trimmed.prefix(40))
        let i = index
        if group, let voice = line.voiceID {
            guard current.lines.contains(where: { $0.id == line.id }) else { return }
            if busy { aliases[VoiceKey(source:line.source,voice:voice)] = label }
            for j in meetings[i].lines.indices where meetings[i].lines[j].sameVoice(as:line) {
                let candidate = meetings[i].lines[j]
                if !includeIndividual && candidate.id != line.id && candidate.protectedSpeaker { continue }
                meetings[i].lines[j].individualSpeaker = label == nil ? nil : false
                meetings[i].lines[j].speaker = label
                enqueue(.edit(selected,meetings[i].lines[j]))
            }
        } else {
            changeLine(line.id) {
                $0.speaker = label
                $0.individualSpeaker = label != nil && $0.voiceID != nil ? true : nil
            }
        }
        if !current.summary.isEmpty || summarizing {
            meetings[i].summary = ""
            meetings[i].summaryQuotes = nil
            saveHeader(i)
            summarize(refresh:true)
        }
    }
    func select(_ id: UUID) {
        guard !busy else { return }
        if panel != nil { overlay() }
        selected = id
        focus = nil
        chatFocus = nil
        tab = 0
        caption = ""
        translated = ""
    }
    func openResult(_ id:UUID, hit:LibraryFilter.Hit? = nil) {
        guard !busy, meetings.contains(where:{ $0.id == id }) else { return }
        select(id)
        chatFocus = hit?.chatIndex
        tab = chatFocus != nil ? 1 : (hit != nil && hit?.line == nil ? 2 : 0)
        focus = hit?.line?.id
        libraryJump += 1
    }
    func remove() {
        guard !busy else { return }
        invalidateSummary(selected)
        deleteCurrent()
        if meetings.isEmpty { addMeeting(Meeting(title: ui("無題の会議"))) }
        select(meetings[0].id)
    }
    func start(_ title: String, file: URL? = nil, items: [Line] = []) async {
        guard !quitting, !busy, !checking else { return }
        guard saveFailure.isEmpty else { error = saveFailure; return }
        if panel != nil { overlay() }
        recorded = 0
        levels = [:]
        phase = ui("音声認識を準備中…")
        if !target.isEmpty && target != language {
            let status = await LanguageAvailability().status(from: .init(identifier: language), to: .init(identifier: target))
            guard status == .installed else {
                phase = ""
                error = ui("翻訳言語を使用できません。システム設定で両言語をダウンロードするか、翻訳を「なし」にしてください。")
                return
            }
        }
        glossary = options.glossary(for:language)
        aliases = [:]
        voices = nil
        if options.speakers {
            phase = ui("話者モデルを準備中…")
            do { voices = try await VoiceGroups.load(from:modelLocation) }
            catch {
                phase = ""
                self.error = ui("話者モデルを読み込めません。「辞書と話者」で再取得するか推定をオフにしてください。\n") + error.localizedDescription
                return
            }
        }
        let name = title.trimmingCharacters(in:.whitespacesAndNewlines)
        let meeting = Meeting(title: name.isEmpty ? (file?.deletingPathExtension().lastPathComponent ?? (ui("会議 ") + Date().formatted())) : name)
        chatFocus = nil
        let id = meeting.id
        let old = selected
        addMeeting(meeting,open:true)
        unnamedRecording = name.isEmpty && file == nil ? id : nil
        selected = id
        await flush()
        guard saveFailure.isEmpty else {
            phase = ""
            voices = nil
            deleteCurrent()
            select(old)
            return
        }
        tab = 0
        focus = nil
        draft = [:]
        caption = ""
        translated = ""
        translation = nil
        if !target.isEmpty && target != language {
            translation = TranslationSession(installedSource: .init(identifier: language), target: .init(identifier: target))
        }
        if let file {
            segment = UUID()
            let receive = receiver(file: true)
            phase = ui("録音を文字起こし中…")
            importJob = Task {
                do {
                    try await transcribeFile(file, language: language, voices:voices, recognizer: recognizer, whisperPrompt: glossary.whisperPrompt, receive: receive)
                    if current.lines.isEmpty && !Task.isCancelled { error = ui("発言を検出できませんでした。") }
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
                draft = [:]
                phase = ui("保存中…")
                importJob = nil
                voices = nil
                if panel != nil { overlay() }
                let empty = current.lines.isEmpty
                if empty { deleteCurrent() }
                else {
                    insertLines(items, at:0)
                    if Task.isCancelled { rename(current.title + ui("（中断）")) }
                    acknowledge(id)
                }
                await flush()
                phase = ""
                if empty { select(old) } else { summarize() }
            }
            return
        }
        await startSegment(previous: old, items: items)
    }

    private func receiver(file: Bool = false) -> Receive {
        let id = selected
        let token = segment
        let offset = recorded
        return { [weak self] name, raw, final, start, finish, voice in
            guard let self, self.selected == id, self.segment == token else { return }
            let text = self.glossary.apply(raw)
            let time = offset + (start.isFinite ? max(0, start) : 0)
            let end = offset + finish
            self.draft[name] = final || text.isEmpty ? nil : text
            self.lastInput = name
            guard !text.isEmpty else { return }
            self.caption = text
            self.translated = ""
            if final {
                let count = self.current.lines.count
                let lines = Kind.sentences(raw).map { original in
                    let corrected = self.glossary.apply(original)
                    return Line(source:name,seconds:time,end:end.isFinite ? end : nil,text:corrected,kind:Kind.detect(corrected),
                                recognizedText:corrected == original ? nil : original,voiceID:voice,speaker:voice.flatMap { self.aliases[VoiceKey(source:name,voice:$0)] },
                                individualSpeaker:voice == nil ? nil : false)
                }
                let position = self.current.lines.lastIndex { $0.seconds <= time }.map { $0 + 1 } ?? 0
                self.insertLines(lines, at:position)
                for line in lines { self.translate(line, id, original: text) }
                if !file && self.current.lines.count / Self.summaryInterval > count / Self.summaryInterval { self.summarize() }
            }
        }
    }

    // A fresh analyzer starts at zero on each resume. Ignore late callbacks from previous segments.
    private func startSegment(previous: UUID?, items: [Line] = []) async {
        let token = UUID()
        segment = token
        let receive = receiver()
        phase = previous == nil ? ui("収録を準備中…") : ui("再開を準備中…")
        let session = newSession { [weak self] failure in
            guard let self, self.segment == token else { return }
            if self.live {
                Task {
                    guard self.segment == token, self.live else { return }
                    await self.togglePause()
                    self.captureError(failure,interrupted:true)
                }
            } else {
                self.captureError(failure)
                if self.preparing { self.cancelStartup() }
            }
        }
        capture = session
        let job = Task { [mode,language] in
            try await session.start(mode: mode, language: language, voices:voices, receive: receive, meter: { [weak self] source, level in
                if self?.segment == token { self?.levels[source] = level }
            }) { [weak self] message in
                if self?.segment == token { self?.phase = message }
            }
            try Task.checkCancellation()
        }
        startup = job
        do {
            try await job.value
            if job.isCancelled { throw CancellationError() }
            startup = nil
            if !items.isEmpty { insertLines(items, at:0) }
            started = Date().addingTimeInterval(-recorded)
            phase = "収録中"
            if previous != nil && showCaptions && panel == nil { overlay() }
        } catch {
            segment = UUID()
            await session.stop(discard: true)
            startup = nil
            capture = nil
            draft = [:]
            levels = [:]
            phase = previous == nil ? "一時停止中" : ""
            if !job.isCancelled { captureError(error) }
            if let previous {
                voices = nil
                if current.lines.isEmpty { deleteCurrent(); select(previous) }
                else { acknowledge(selected) }
            }
        }
    }
    func togglePause() async {
        if paused {
            guard !quitting, saveFailure.isEmpty else { error = saveFailure; return }
            await startSegment(previous: nil)
        }
        else if live {
            await finishSegment(ui("一時停止の準備中…"))
            await flush()
            phase = "一時停止中"
        }
    }
    private func finishSegment(_ message: String) async {
        recorded = elapsed
        phase = message
        await capture?.stop(discard: false)
        segment = UUID()
        capture = nil
        draft = [:]
        levels = [:]
        recorded = current.lines.lazy.filter(\.isSpeech).reduce(recorded) { max($0,$1.end ?? 0) }
    }
    func stop() async {
        guard recording else { return }
        if live { await finishSegment(ui("議事録を整理中…")) }
        phase = ui("保存中…")
        voices = nil
        acknowledge(selected)
        await flush()
        phase = ""
        summarize()
        checkpoint = nil
        if unnamedRecording == selected {
            unnamedRecording = nil
            scheduleTitle(selected)
        }
        if panel != nil { overlay() }
        tab = 0
        restoreMain()
    }
    private func scheduleTitle(_ id: UUID) {
        guard automaticTitles, !quitting, saveFailure.isEmpty, aiAvailable,
              titleJobs[id] == nil, let meeting = meetings.first(where:{ $0.id == id }) else { return }
        let generate = ai.title
        titleJobs[id] = Task {
            defer { if !Task.isCancelled { titleJobs[id] = nil } }
            // Let the final summary finish before asking the same model for a title.
            while let summary = summaryJobs[id], !Task.isCancelled { await summary.value }
            guard !Task.isCancelled else { return }
            let excerpts = Task.detached(priority:.utility) { MeetingTitle.prompt(meeting.lines) }
            guard let prompt = await excerpts.value, !Task.isCancelled else { return }
            do {
                let result = try await generate(prompt)
                guard !Task.isCancelled, !quitting, saveFailure.isEmpty,
                      let title = MeetingTitle.clean(result),
                      let i = meetings.firstIndex(where:{ $0.id == id && $0.title == meeting.title }) else { return }
                meetings[i].title = title
                saveHeader(i)
            } catch {
                // The current title is already saved. Generation is optional.
            }
        }
    }

    func toggleRecording() async {
        if recording { await stop() }
        else if canQuickStart { await start("") }
    }
    func translate(_ line: Line, _ id: UUID, original: String) {
        guard let session = translation else { return }
        let before = translationQueue
        translating += 1
        translationQueue = Task {
            defer { translating -= 1 }
            await before?.value
            guard meetings.contains(where: { $0.id == id }) else { return }
            do {
                let text = try await session.translate(line.text).targetText
                changeLine(line.id, in:id) { item in
                    if item.text == line.text { item.translation = text }
                }
                if selected == id && caption == original { translated += (translated.isEmpty ? "" : " ") + text }
            } catch {
                if translation === session {
                    translation = nil
                    guard selected == id, self.error.isEmpty else { return }
                    self.error = ui("翻訳できません。システム設定で両言語をダウンロードしてください。\n") + error.localizedDescription
                }
            }
        }
    }
    private func invalidateSummary(_ id: UUID) {
        cancelSummary(id)
        summarizedThrough[id] = nil
        if checkpoint?.meeting == id { checkpoint = nil }
    }
    private func cancelSummary(_ id: UUID) {
        summaryJobs.removeValue(forKey:id)?.cancel()
        summaryTarget[id] = nil
        queuedSummary.remove(id)
    }
    func chooseSummary(_ mode:SummaryTemplate) {
        guard mode != .custom, mode != current.summaryMode, aiAvailable else { return }
        if current.lines.isEmpty {
            meetings[index].summaryTemplate = mode.rawValue
            saveHeader(index)
            return
        }
        invalidateSummary(selected)
        scheduleSummary(selected,using:mode)
    }
    func summarize(refresh: Bool = false) {
        guard aiAvailable, !current.lines.isEmpty else { return }
        if refresh {
            summaryProblems[selected] = nil
            invalidateSummary(selected)
        }
        scheduleSummary(selected)
    }
    // A late line can invalidate the latest summary while leaving an earlier
    // prefix intact. Continue from that prefix, keeping the displayed notes
    // unchanged until the whole update succeeds.
    private func scheduleSummary(_ id: UUID, using requested:SummaryTemplate? = nil) {
        guard !quitting, let i = meetings.firstIndex(where:{ $0.id == id }) else { return }
        if summaryProblems[id]?.pauseAutomaticSummary == true && requested == nil { return }
        let count = meetings[i].lines.count
        if let target = summaryTarget[id] {
            if target < count { queuedSummary.insert(id) }
            return
        }
        let fallback = summarizedThrough[id] == nil && checkpoint?.meeting == id ? checkpoint : nil
        let from = summarizedThrough[id] ?? fallback?.count ?? 0
        guard count > from else { return }
        let previous = fallback?.result ?? (from == 0 ? LocalSummary.Result() :
            LocalSummary.Result(text:meetings[i].summary, quotes:meetings[i].summaryQuotes))
        let mode = requested ?? meetings[i].summaryMode
        let lines = Array(meetings[i].lines.dropFirst(from))
        summaryProblems[id] = nil
        summaryTarget[id] = count
        summaryJobs[id] = Task {
            defer {
                if !Task.isCancelled {
                    summaryJobs[id] = nil
                    summaryTarget[id] = nil
                    if queuedSummary.remove(id) != nil { scheduleSummary(id) }
                }
            }
            do {
                try Task.checkCancellation()
                var base = SummaryCheckpoint(meeting:id,count:from,result:previous)
                let summary: LocalSummary.Result
                // Repeated late arrivals must not pin the rollback point to
                // the start. Advance it before processing the newest six.
                let interval = Self.summaryInterval
                if recording && selected == id && lines.count > 2 * interval && requested == nil {
                    let prefix = try await ai.summarize(mode, previous, Array(lines.dropLast(interval)))
                    try Task.checkCancellation()
                    base = SummaryCheckpoint(meeting:id,count:count-interval,result:prefix)
                    summary = try await ai.summarize(mode, prefix, Array(lines.suffix(interval)))
                } else {
                    summary = try await ai.summarize(mode, previous, lines)
                }
                guard !Task.isCancelled, let i = meetings.firstIndex(where: { $0.id == id }) else { return }
                // An empty selection is a valid result for new extractive minutes.
                // Keep an existing summary if a manual regeneration found nothing.
                let noHighlights = mode == .meeting && summary.quotes?.isEmpty == true
                guard !summary.text.isEmpty || (noHighlights && meetings[i].summary.isEmpty) else {
                    throw Issue(ui("この形式でまとめられる情報が見つかりませんでした。"))
                }
                meetings[i].summary = summary.text
                meetings[i].summaryQuotes = summary.quotes
                meetings[i].summaryTemplate = mode.rawValue
                saveHeader(i)
                summarizedThrough[id] = count
                if recording && selected == id && base.count > 0 { checkpoint = base }
            } catch {
                guard !Task.isCancelled else { return }
                summaryProblems[id] = AIProblem.describe(error)
            }
        }
    }
    @discardableResult
    func ask(_ input: String, scope: ChatScope = .meeting) -> Bool {
        let question = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quitting, !question.isEmpty, question.count <= 300, !aiBusy, aiAvailable,
              scope != .summary || !current.summary.isEmpty else { return false }
        chatFocus = nil
        let id = selected
        let snapshot = current
        let entry = (scope == .meeting ? ui("あなた　") : ui("あなた（") + ui(scope.rawValue) + (AppLanguage.english ? ")  " : "）　")) + question
        if chatFailure == nil || current.chat.last != entry {
            meetings[index].chat.append(entry)
            saveHeader(index)
        }
        chatFailures[id] = nil
        answering = id
        Task {
            defer { answering = nil }
            do {
                let job = Task.detached(priority:.userInitiated) { try scope.context(question, in:snapshot) }
                let context = try await withTaskCancellationHandler { try await job.value } onCancel:{ job.cancel() }
                guard !quitting, meetings.contains(where:{ $0.id == id }) else { return }
                let answer = try await ai.answer(scope, context.prompt)
                if let i = meetings.firstIndex(where: { $0.id == id }) {
                    if !context.sources.isEmpty {
                        let position = meetings[i].chat.count
                        if meetings[i].chatSources == nil { meetings[i].chatSources = [:] }
                        meetings[i].chatSources?[position] = context.sources
                    }
                    meetings[i].chat.append(context.annotated(answer))
                    saveHeader(i)
                }
            } catch {
                guard meetings.contains(where: { $0.id == id }) else { return }
                chatFailures[id] = ChatFailure(question: question, reason: AIProblem.describe(error).message)
            }
        }
        return true
    }
    func context(_ line: Line) -> String {
        guard let meeting = meetings.first(where: { $0.id == line.origin }),
              let j = meeting.lines.firstIndex(where: { $0.id == line.originLine }) else {
            return ui("元の会議は見つかりませんでした。")
        }
        let range = max(0,j-1)..<min(meeting.lines.count,j+2)
        return ([meeting.title, meeting.date.formatted()] + range.map { i in
            let row = meeting.lines[i]
            return (i == j ? "◆ " : "") + row.label + "\n" + row.text
        }).joined(separator: "\n\n")
    }
}
