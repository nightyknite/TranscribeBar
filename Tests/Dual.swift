import Speech
import AVFoundation
import Translation

@main struct Dual {
    @MainActor static func main() async throws {
        let inputs = ["マイク","PC音声"]
        var results = [String:String]()
        var partials = Set<String>()
        var times = [String:[Double]]()
        let groups = CommandLine.arguments.count > 3 ? try await VoiceGroups.load(from:URL(fileURLWithPath:CommandLine.arguments[3])) : nil
        var labeled = Set<String>()
        var detected = Set<String>()
        var channels = [Channel]()
        let stream = Capture { print($0) }
        var files = [AVAudioFile]()
        for (index,name) in inputs.enumerated() {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[index+1]))
            files.append(file)
            let module = SpeechTranscriber(locale: Locale(identifier:"ja_JP"), preset:.timeIndexedProgressiveTranscription)
            guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[module]) else { throw Issue("モデル未導入") }
            let ch = Channel(name,module,fmt)
            ch.voices = groups
            ch.meter = { key,value in if value > 0.05 { detected.insert(key) } }
            try await ch.start({ key,text,final,time,end,speaker in
                precondition(time.isFinite && end > time)
                if final {
                    results[key,default:""] += text
                    times[key,default:[]].append(time)
                    if speaker != nil { labeled.insert(key) }
                }
                else if !text.isEmpty { partials.insert(key) }
            }, { print($0) })
            channels.append(ch)
        }
        while files.contains(where: { $0.framePosition < $0.length }) {
            for (file,ch) in zip(files,channels) where file.framePosition < file.length {
                let b = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity: UInt32(file.processingFormat.sampleRate/50))!
                try file.read(into:b)
                do {
                    var sample: CMSampleBuffer?
                    let count = Int(b.frameLength)
                    let pts = CMTime(seconds:100 + (ch.name == "PC音声" ? 1.75 : 0),preferredTimescale:16000) + CMTime(value:file.framePosition-Int64(count),timescale:Int32(file.processingFormat.sampleRate))
                    let status = CMAudioSampleBufferCreateWithPacketDescriptions(allocator:kCFAllocatorDefault, dataBuffer:nil, dataReady:false, makeDataReadyCallback:nil,refcon:nil, formatDescription:b.format.formatDescription,sampleCount:count,presentationTimeStamp:pts,packetDescriptions:nil,sampleBufferOut:&sample)
                    guard status == noErr, let sample else { throw Issue("sample creation failed") }
                    let copied = CMSampleBufferSetDataBufferFromAudioBufferList(sample,blockBufferAllocator:nil,blockBufferMemoryAllocator:nil,flags:0,bufferList:b.audioBufferList)
                    guard copied == noErr, CMSampleBufferSetDataReady(sample) == noErr else { throw Issue("sample data failed") }
                    try stream.deliver(sample,to:ch)
                }
            }
            try await Task.sleep(for:.milliseconds(20))
        }
        for ch in channels { try await ch.finish() }
        print(results,partials,"音量検出",detected)
        guard results["マイク"]?.contains("火曜日") == true, results["PC音声"]?.contains("金曜日") == true, partials.count == 2, detected.count == 2 else { throw Issue("同時認識の検証失敗") }
        print("Sentence timestamps",times)
        precondition((times["PC音声"]?.first ?? 0) >= 1.75)
        precondition((times["マイク"]?.first ?? 1) < 1)
        if groups != nil { precondition(labeled.count == 2) }
        let ja = Locale.Language(identifier:"ja")
        let en = Locale.Language(identifier:"en")
        let status = await LanguageAvailability().status(from:ja,to:en)
        print("Translation",status)
        if status == .installed {
            let session = TranslationSession(installedSource:ja,target:en)
            print(try await session.translate(results["マイク"]!).targetText)
        }
    }
}
