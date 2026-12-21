import AVFoundation

@main struct TurboCheck {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path:UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:folder) }
        let model = folder.appending(path:TurboModel.name)
        let input = folder.appending(path:"candidate")
        precondition(!TurboModel.available(at:model))
        if CommandLine.arguments.contains("--download") {
            try await TurboModel.install(at:model)
        } else {
            try fm.copyItem(at:URL.currentDirectory().appending(path:"build/whisper/" + TurboModel.name),to:input)
            try TurboModel.publish(input,at:model)
        }
        precondition(TurboModel.available(at:model))
        // Same-size corruption must not replace the working model.
        try fm.copyItem(at:model,to:input)
        let handle = try FileHandle(forWritingTo:input)
        try handle.write(contentsOf:Data("corrupt".utf8))
        try handle.close()
        do {
            try TurboModel.publish(input,at:model)
            fatalError("Unexpectedly accepted invalid model")
        } catch is Issue {}
        let decoder = try await WhisperDecoder.load("ja-JP",engine:.turbo,model:model)
        let root = URL.currentDirectory().appending(path:"build/whisper")
        let sample = root.appending(path:"mixed.aiff")
        var text = ""
        let output = WhisperOutput(decoder:decoder,name:"録音",voices:nil) { _,word,final,_,_,_ in
            if final { text += word }
        }
        try await output.transcribe(sample)
        print("Turbo import",text)
        precondition(!text.isEmpty)
        let file = try AVAudioFile(forReading:sample)
        let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(file.length))!
        try file.read(into:buffer)
        var live = ""
        let liveOutput = WhisperOutput(decoder:decoder,name:"マイク",voices:nil) { _,word,final,_,_,_ in
            if final { live += word }
        }
        let channel = try WhisperChannel(liveOutput) { error in fatalError(error.localizedDescription) }
        try channel.feed(buffer,time:0)
        await channel.finish(discard:false)
        print("Turbo live",live)
        precondition(!live.isEmpty)
        let small = try await WhisperDecoder.load("ja-JP",engine:.whisper,model:root.appending(path:WhisperDecoder.modelName))
        let parts = try await small.recognize(AudioTimeline.mono(buffer))
        precondition(!parts.isEmpty)
        print("Small still works after failed replacement")
    }
}
