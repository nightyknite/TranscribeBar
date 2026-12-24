import AVFoundation

// Use the same 10 ms input buffers for each run. No microphone or model required.
private final class Probe: AudioFeed {
    var count = 0
    var checksum:UInt64 = 0
    override func consume(_ buffer:AVAudioPCMBuffer, time:Double?) throws {
        let samples = AudioTimeline.mono(buffer)
        count += samples.count
        for x in samples { checksum = checksum &* 31 &+ UInt64(x.bitPattern) }
    }
}

// Apple Speech can read earlier buffers after feed() returns.
private final class RetainingProbe: AudioFeed {
    var retained = [AVAudioPCMBuffer]()
    override func consume(_ buffer:AVAudioPCMBuffer, time:Double?) {
        retained.append(buffer)
    }
}

@main struct AudioLoadCheck {
    @MainActor static func checkBuffers(_ target:AVAudioFormat) async throws {
        let reference = RetainingProbe("reference",target)
        let reuse = Probe("reuse",target,reuseOutput:true)
        reuse.echo = EchoFilter()
        var values = [String:[Double]]()
        let feeds:[AudioFeed] = [reference,reuse]
        for feed in feeds { feed.meter = { key,value in values[key,default:[]].append(value) } }
        let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
        let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:1024)!
        var time = 0.0
        for i in 0..<200 {
            let n = [480,480,1024,1024,240][i%5]
            input.frameLength = UInt32(n)
            input.floatChannelData![0].update(repeating:Float(i%17)/20,count:n)
            for feed in feeds { try feed.feed(input,time:time) }
            time += Double(n)/48000
        }
        try await Task.sleep(for:.milliseconds(20))
        let original = reference.retained.flatMap(AudioTimeline.mono)
        precondition(reuse.count == original.count)
        precondition(reuse.checksum == original.reduce(UInt64(0)) { $0 &* 31 &+ UInt64($1.bitPattern) })
        precondition(values["reference"] != nil && values["reference"] == values["reuse"])
    }

    @MainActor static func main() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
        let target = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1)!
        let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:480)!
        input.frameLength = 480
        let echo = EchoFilter()
        let feeds = ["マイク","PC音声"].map { Probe($0,target,reuseOutput:true) }
        var levels = [String:[Double]]()
        for feed in feeds {
            feed.echo = echo
            feed.meter = { name,value in levels[name,default:[]].append(value) }
        }
        let start = clock()
        for i in 0..<6000 {
            // Ten seconds quiet, ten seconds stable, ten seconds varying, repeat.
            let phase = (i/1000)%3
            let gain:Float = phase == 0 ? 0 : phase == 1 ? 0.2 : Float((i/10)%20+1)/40
            let data = input.floatChannelData![0]
            for j in 0..<480 { data[j] = gain * Float(j%48-24)/24 }
            for feed in feeds { try feed.feed(input,time:Double(i)/100) }
            if i%100 == 99 { await Task.yield() }
        }
        try await Task.sleep(for:.milliseconds(20))
        let ms = Double(clock()-start)*1000/Double(CLOCKS_PER_SEC)
        let events = levels.values.reduce(0) { $0 + $1.count }
        print("CPU ms",ms,"meter callbacks",events,"frames/channel",feeds[0].count,"checksum",feeds[0].checksum)
        precondition(feeds[0].count > 950000 && feeds[0].count == feeds[1].count)
        precondition(feeds[0].checksum == feeds[1].checksum)
        precondition(events < 500)
        for feed in feeds {
            let values = levels[feed.name]!
            precondition(values.first == 0 && values.contains { $0 > 0.7 })
            precondition(values.last! > 0.7 && values.dropFirst().contains(0))
        }
        try await checkBuffers(target)
        try await checkBuffers(AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!)
        print("Variable buffer sizes, Float32 and Int16 levels, retained PCM OK")
    }
}
