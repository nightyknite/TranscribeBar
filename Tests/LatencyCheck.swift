import AVFoundation

@main struct LatencyCheck {
    @MainActor static func main() async throws {
        let root = URL.currentDirectory().appending(path:"build/whisper")
        let file = try AVAudioFile(forReading:root.appending(path:"latency.aiff"))
        let audio = try AudioTimeline.read(file,0,10)
        let fmt = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        let buffer = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:1600)!
        let clock = ContinuousClock()
        for engine in [SpeechEngine.whisper,.turbo] {
            let model = root.appending(path:engine == .turbo ? TurboModel.name : WhisperDecoder.modelName)
            if engine == .turbo && !TurboModel.available(at:model) {
                print("Skipping Turbo (model not cached)")
                continue
            }
            let decoder = try await WhisperDecoder.load("ja-JP",engine:engine,model:model)
            _ = try await decoder.recognize(Array(audio.prefix(32000)))
            var baseline = [String]()
            for preview in [false,true] {
                var finalized = [String]()
                var drafts = [String]()
                var failure: Error?
                let start = clock.now
                let output = WhisperOutput(decoder:decoder,name:"マイク",voices:nil) { _,text,final,_,_,speaker in
                    print(engine.rawValue, preview, final ? "final" : "draft", start.duration(to:clock.now),text)
                    if final { finalized.append(text) }
                    else {
                        precondition(preview && speaker == nil)
                        drafts.append(text)
                    }
                }
                let channel = try WhisperChannel(output,wantsPreview:{preview}) { failure = $0 }
                for index in stride(from:0,to:audio.count,by:1600) {
                    let count = min(1600,audio.count-index)
                    buffer.frameLength = UInt32(count)
                    audio.withUnsafeBufferPointer { source in
                        buffer.floatChannelData![0].update(from:source.baseAddress!+index,count:count)
                    }
                    try await clock.sleep(until:start.advanced(by:.seconds(Double(index+count)/16000)))
                    try channel.consume(buffer,time:Double(index)/16000)
                }
                await channel.finish(discard:false)
                if let failure { throw failure }
                precondition(!finalized.isEmpty)
                if preview {
                    precondition(!drafts.isEmpty && finalized == baseline)
                } else {
                    precondition(drafts.isEmpty)
                    baseline = finalized
                }
            }
            for count in [38400,83200,min(128000,audio.count)] {
                let begin = clock.now
                _ = try await decoder.recognize(Array(audio.prefix(count)))
                print(engine.rawValue,"decode",count,begin.duration(to:clock.now))
            }
        }
    }
}
