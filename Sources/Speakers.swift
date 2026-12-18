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
                throw Issue("話者モデルの検証に失敗しました。再ダウンロードしてください。")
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
            guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Issue("話者モデルを取得できません。") }
            try fm.moveItem(at:url,to:tmp.appending(path:key))
        }
        try verify(tmp)
        try Task.checkCancellation()
        if fm.fileExists(atPath:destination.path) {
            _ = try fm.replaceItemAt(destination,withItemAt:tmp)
        } else { try fm.moveItem(at:tmp,to:destination) }
    }
}

// One actor per meeting. Embeddings are kept in memory only, scoped to each input.
actor VoiceGroups {
    private let model: MLModel
    private struct Group {
        var source: String
        var center: [Float]
        var count: Int
    }
    private var groups = [Group]()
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
    private func normalized(_ v:[Float]) -> [Float] {
        let norm = sqrt(v.reduce(Float.zero) { $0 + $1*$1 })
        return norm > 0 ? v.map { $0/norm } : []
    }
    func label(_ samples:[Float], source:String) throws -> String? {
        guard samples.count >= 16000, samples.contains(where:{ abs($0) > 0.003 }) else { return nil }
        let n = 160320
        let audio = try MLMultiArray(shape:[1,NSNumber(value:n)], dataType:.float32)
        let dest = audio.dataPointer.assumingMemoryBound(to:Float.self)
        // Repeat shorter phrases to fill the fixed-length waveform.
        samples.withUnsafeBufferPointer { buf in
            for i in stride(from:0,to:n,by:buf.count) {
                dest.advanced(by:i).update(from:buf.baseAddress!,count:min(buf.count,n-i))
            }
        }
        let input = try MLDictionaryFeatureProvider(dictionary:["audio":audio])
        guard let output = try model.prediction(from:input).featureValue(for:"embedding")?.multiArrayValue else {
            throw Issue("話者モデルの出力を取得できません。")
        }
        let v = normalized((0..<output.count).map { output[$0].floatValue })
        guard !v.isEmpty else { return nil }
        var score:Float = -1
        var best = 0
        for i in groups.indices where groups[i].source == source {
            let similarity = zip(groups[i].center,v).reduce(Float.zero) { $0 + $1.0 * $1.1 }
            if similarity > score { score = similarity; best = i }
        }
        if score < 0.42 {
            guard samples.count >= 24000, groups.count < 12 else { return nil }
            best = groups.count
            groups.append(Group(source:source,center:v,count:1))
        } else if score > 0.55 {
            let weight = Float(min(12,groups[best].count))
            groups[best].center = normalized(zip(groups[best].center,v).map { $0 * weight + $1 })
            groups[best].count += 1
        }
        return "話者" + String(UnicodeScalar(65+best)!)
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
