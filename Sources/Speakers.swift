import AVFoundation
import CoreML
import CryptoKit

enum SpeakerModel {
    static let name = "ReDimNet2-B6.mlpackage"
    static let location = URL.applicationSupportDirectory.appending(path:"JotBaton/Models/" + name)
    static let files = [
        "Manifest.json":"190aa2fad9e171d3fdcfa70c794ae8e564724db8ab6b7b796e54ac24a18c1407",
        "Data/com.apple.CoreML/model.mlmodel":"0f44226ecb38ccb0b449e0d50e24c7e2fdb8b51eb5d336ffa6ac36db409ecff8",
        "Data/com.apple.CoreML/weights/weight.bin":"ff8c5079f4b38248542e0de8986819fb9711aba57866c8b2f685dc546acac020"
    ]
    static func verify(_ package:URL) throws {
        for (path,digest) in files {
            let data = try Data(contentsOf:package.appending(path:path),options:.mappedIfSafe)
            guard SHA256.hash(data:data).map({ String(format:"%02x",$0) }).joined() == digest else {
                throw Issue(ui("話者モデルの検証に失敗しました。再ダウンロードしてください。"))
            }
        }
    }
    static func install(at destination:URL = location) async throws {
        let base = "https://huggingface.co/Yehor/ReDimNet2-B6-CoreML/resolve/12d6242bad5f9dc9c72ec437a3bd286166511e4a/"
        let fm = FileManager.default
        let folder = destination.deletingLastPathComponent()
        let tmp = folder.appending(path:UUID().uuidString + ".mlpackage")
        try fm.createDirectory(at:tmp.appending(path:"Data/com.apple.CoreML/weights"),withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:tmp) }
        let session = URLSession(configuration:.ephemeral)
        defer { session.invalidateAndCancel() }
        for key in files.keys.sorted() {
            try Task.checkCancellation()
            let (url,res) = try await session.download(from:URL(string:base + name + "/" + key)!)
            guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Issue(ui("話者モデルを取得できません。")) }
            try fm.moveItem(at:url,to:tmp.appending(path:key))
        }
        try verify(tmp)
        try Task.checkCancellation()
        if fm.fileExists(atPath:destination.path) {
            _ = try fm.replaceItemAt(destination,withItemAt:tmp)
        } else { try fm.moveItem(at:tmp,to:destination) }
    }
}

// Keep ambiguous turns unlabelled. A low score can start a new group only
// when enough voice audio is available to serve as its first example.
struct SpeakerClusters {
    private struct Group {
        var source: String
        var center: [Float]
        var pitch: Float?
        var count = 1
    }

    private var groups = [Group]()

    mutating func label(_ embedding: [Float], source: String, canEnroll: Bool, pitch: Float? = nil) -> String? {
        let voice = Self.normalized(embedding)
        guard !voice.isEmpty else { return nil }
        var best: Int?
        var first: Float = -1
        var second: Float = -1
        for (index, group) in groups.enumerated() where group.source == source && group.center.count == voice.count {
            let score = zip(group.center,voice).reduce(Float.zero) { $0 + $1.0 * $1.1 }
            // Pitch can veto a weak match, never identify someone on its own.
            if let pitch, let reference = group.pitch, score < 0.75,
               max(pitch,reference) > 1.75 * min(pitch,reference) { continue }
            if score > first {
                second = first
                first = score
                best = index
            } else {
                second = max(second,score)
            }
        }
        let index: Int
        if first < 0.36 {
            guard canEnroll, groups.count < 12 else { return nil }
            index = groups.count
            groups.append(Group(source:source,center:voice,pitch:pitch))
        } else {
            let minimum: Float = canEnroll ? 0.48 : 0.60
            guard let best, first >= minimum, first - second >= 0.08 else { return nil }
            index = best
            if canEnroll && first >= 0.58 && first - second >= 0.12 {
                let weight = Float(min(12,groups[index].count))
                groups[index].center = Self.normalized(zip(groups[index].center,voice).map { $0 * weight + $1 })
                if let pitch {
                    let previous = groups[index].pitch ?? pitch
                    if max(previous,pitch) <= 1.75 * min(previous,pitch) {
                        groups[index].pitch = (previous * weight + pitch) / (weight+1)
                    }
                }
                groups[index].count += 1
            }
        }
        return "話者" + String(UnicodeScalar(65+index)!)
    }

    private static func normalized(_ values: [Float]) -> [Float] {
        let norm = sqrt(values.reduce(Float.zero) { $0 + $1*$1 })
        guard norm.isFinite, norm > 0 else { return [] }
        return values.map { $0 / norm }
    }
}

// Trim surrounding silence and count active frames before repeating the audio.
// Long pauses must not qualify a short acknowledgement as a new speaker.
struct SpeakerSample {
    let waveform: ArraySlice<Float>
    let canEnroll: Bool
    let quiet: Bool

    // Median fundamental frequency from voiced 50 ms windows. Downsample
    // to 4 kHz for autocorrelation and reject short or unstable estimates.
    var pitch: Float? {
        guard canEnroll else { return nil }
        var estimates = [Int]()
        var frame = [Float](repeating:0,count:200)
        let start = waveform.startIndex
        for offset in stride(from:start,through:waveform.endIndex-800,by:640) {
            var sum: Float = 0
            for i in frame.indices {
                let j = offset+i*4
                let value = waveform[j]+waveform[j+1]+waveform[j+2]+waveform[j+3]
                frame[i] = value
                sum += value
            }
            var energy: Float = 0
            for i in frame.indices {
                frame[i] -= sum/200
                energy += frame[i]*frame[i]
            }
            guard energy > 0.0128 else { continue }
            var best = energy * 0.45
            var period = 0
            for lag in 12...57 {
                var correlation: Float = 0
                for i in lag..<200 { correlation += frame[i]*frame[i-lag] }
                if correlation > best { period = lag; best = correlation }
            }
            if period != 0 { estimates.append(period) }
        }
        guard estimates.count >= 12 else { return nil }
        estimates.sort()
        let n = estimates.count
        guard estimates[3*n/4]*2 <= estimates[n/4]*3 else { return nil }
        return 4000 / Float(estimates[n/2])
    }

    init?(_ samples: [Float], length: Int) {
        let input = samples.prefix(length)
        let peak = input.reduce(Float.zero) { max($0,abs($1)) }
        guard peak.isFinite, peak >= 0.001 else { return nil }
        quiet = peak < 0.02
        let gain = min(100,0.2/peak)
        let available = gain > 1 ? input.map { $0*gain }[...] : input
        let frameSize = 320
        var first: Int?
        var last = 0
        var active = 0
        var lowest = Float.infinity
        var highest: Float = 0
        for start in stride(from:0,to:available.count,by:frameSize) {
            let end = min(start+frameSize,available.count)
            var low: Float = 1
            var high: Float = -1
            for sample in available[start..<end] {
                low = min(low,sample)
                high = max(high,sample)
            }
            if end-start == frameSize {
                lowest = min(lowest,high-low)
                highest = max(highest,high-low)
            }
            guard high-low >= 0.008 else { continue }
            if first == nil { first = start }
            last = end
            active += end-start
        }
        guard let first, active >= 9600, peak >= 0.02 || highest > 2*lowest else { return nil }
        waveform = available[max(0,first-640)..<min(available.count,last+640)]
        canEnroll = last-first >= 24000 && active >= 17600
    }
}

// One actor per meeting. Embeddings stay in memory and match only within each input.
actor VoiceGroups {
    private let model: MLModel
    private var clusters = SpeakerClusters()
    private init(model:MLModel) { self.model = model }
    static func load(from package:URL = SpeakerModel.location) async throws -> VoiceGroups {
        try SpeakerModel.verify(package)
        let compiled = try await MLModel.compileModel(at:package)
        defer { try? FileManager.default.removeItem(at:compiled) }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let model = try MLModel(contentsOf:compiled,configuration:config)
        return VoiceGroups(model:model)
    }

    func label(_ samples:[Float], source:String) throws -> String? {
        let n = 160320
        guard let sample = SpeakerSample(samples,length:n) else { return nil }
        let pitch = sample.pitch
        // Do not turn amplified background noise into a new speaker.
        guard !sample.quiet || pitch != nil else { return nil }
        let audio = try MLMultiArray(shape:[1,NSNumber(value:n)], dataType:.float32)
        let dest = audio.dataPointer.assumingMemoryBound(to:Float.self)
        // Repeat the trimmed excerpt to fill the input expected by the model.
        sample.waveform.withUnsafeBufferPointer { buf in
            guard let start = buf.baseAddress else { return }
            for i in stride(from:0,to:n,by:buf.count) {
                dest.advanced(by:i).update(from:start,count:min(buf.count,n-i))
            }
        }
        let input = try MLDictionaryFeatureProvider(dictionary:["audio":audio])
        guard let output = try model.prediction(from:input).featureValue(for:"embedding")?.multiArrayValue else {
            throw Issue(ui("話者モデルの出力を取得できません。"))
        }
        return clusters.label((0..<output.count).map { output[$0].floatValue }, source:source, canEnroll:sample.canEnroll, pitch:pitch)
    }
}

// Use a bounded rolling window for live input. The analyzer's time is measured
// in converted audio frames. Each anchor maps that time to the shared stream PTS.
final class AudioTimeline: @unchecked Sendable {
    private let lock = NSLock()
    private var anchors: [(start:Double,offset:Double)] = []
    private var position:Int64 = 0
    private var chunks: [(start:Double,pcm:[Float])] = []
    func append(_ buffer: AVAudioPCMBuffer, time:Double?, keep:Bool) {
        let rate = buffer.format.sampleRate
        let values = keep ? Self.mono(buffer) : []
        lock.withLock {
            let start = Double(position)/rate
            if let time, time.isFinite {
                let delta = time - start
                if anchors.isEmpty || delta > anchors.last!.offset + 0.04 {
                    anchors.append((start,max(0,delta)))
                }
            }
            position += Int64(buffer.frameLength)
            if !values.isEmpty {
                chunks.append((start,values))
                if let first = chunks.first, first.start < start-46 { chunks.removeAll { $0.start < start-45 } }
            }
        }
    }
    func map(_ time:Double, end:Bool = false) -> Double {
        lock.withLock {
            time + (anchors.last(where:{ end ? $0.start < time : $0.start <= time })?.offset ?? 0)
        }
    }
    func samples(_ start:Double,_ end:Double) -> [Float] {
        let parts = lock.withLock { chunks.filter { $0.start < end && $0.start+Double($0.pcm.count)/16000 > start } }
        var result = [Float]()
        for part in parts {
            let a = max(0,Int(((start-part.start)*16000).rounded()))
            let b = min(part.pcm.count,Int(((end-part.start)*16000).rounded()))
            if b > a { result.append(contentsOf:part.pcm[a..<b]) }
        }
        return result
    }
    static func mono(_ b:AVAudioPCMBuffer) -> [Float] {
        let count = Int(b.frameLength)
        guard count > 0 else { return [] }
        if b.format.sampleRate == 16000 && b.format.channelCount == 1 {
            if let data = b.int16ChannelData?[0] { return (0..<count).map { Float(data[$0])/32768 } }
            if let data = b.floatChannelData?[0] { return Array(UnsafeBufferPointer(start:data,count:count)) }
        }
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate:16000,channels:1),
              let converter = AVAudioConverter(from:b.format,to:fmt),
              let converted = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:UInt32(ceil(Double(count)*16000/b.format.sampleRate))+32) else { return [] }
        var sent = false
        var error:NSError?
        converter.convert(to:converted,error:&error) { _,state in
            if sent { state.pointee = .endOfStream; return nil }
            state.pointee = .haveData; sent = true; return b
        }
        return error == nil ? mono(converted) : []
    }
    static func read(_ file:AVAudioFile,_ start:Double,_ end:Double) throws -> [Float] {
        let rate = file.processingFormat.sampleRate
        let first = AVAudioFramePosition(max(0,start)*rate)
        let frames = min(file.length-first,AVAudioFramePosition(min(end-start,10.02)*rate))
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(frames)) else { return [] }
        file.framePosition = first
        try file.read(into:pcm)
        return mono(pcm)
    }
}
