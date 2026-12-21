import AVFoundation

@main struct SpeakerVoices {
    static func main() async throws {
        let package = URL(fileURLWithPath:CommandLine.arguments[1])
        let groups = try await VoiceGroups.load(from:package)
        var expected = [String:String]()
        for (i,gain) in [Float(1),0.5,0.01,0.006].enumerated() {
            for name in ["Kyoko","Eddy","Flo"] {
                let url = URL.currentDirectory().appending(path:"build/speaker19/\(name)-\(min(i,2)).aiff")
                let file = try AVAudioFile(forReading:url)
                let pcm = try AudioTimeline.read(file,0,10)
                let label = try await groups.label(pcm.map { $0*gain },source:"録音")
                print(name,gain,label ?? "-")
                guard let label else { throw Issue("Missing speaker for " + name) }
                if i == 0 { expected[name] = label }
                guard expected[name] == label else { throw Issue("Split speaker " + name) }
            }
        }
        guard Set(expected.values).count == 3 else { throw Issue("Merged different voices") }
    }
}
