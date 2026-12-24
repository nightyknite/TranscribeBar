import AVFoundation

// One instance per dual-input recording segment. Audio callbacks supply only
// peak levels. Keep neither PCM nor a growing history of recognized utterances.
final class EchoFilter: @unchecked Sendable {
    private struct Level {
        var tick = -1
        var peak: Float = 0
    }
    private struct Phrase {
        let mic: Bool
        let key: String
        let start: Double
        let end: Double
    }
    private let lock = NSLock()
    private static let rate = 50
    private static let capacity = 60 * rate
    private var micLevels = Array(repeating:Level(), count:capacity)
    private var pcLevels = Array(repeating:Level(), count:capacity)
    @MainActor private var recent = [Phrase]()

    // ScreenCaptureKit's two streams can deliver different buffer sizes.
    // Return the peak of this buffer only, excluding older samples in the
    // same tick. The UI meter can reuse it without a second PCM scan.
    @discardableResult
    func observe(_ buffer: AVAudioPCMBuffer, mic: Bool, time: Double) -> Float? {
        guard time.isFinite, time >= 0, time < 1e9 else { return nil }
        let scale = buffer.format.sampleRate / Double(Self.rate)
        guard scale >= 1 else { return nil }
        let start = time * Double(Self.rate)
        let count = Int(buffer.frameLength)
        let floats = buffer.floatChannelData?[0]
        let ints = buffer.int16ChannelData?[0]
        var maximum: Float = 0
        var index = 0
        lock.withLock {
            while index < count {
                let tick = Int(start + (Double(index)+0.5) / scale)
                let end = min(count,max(index+1,Int(((Double(tick+1)-start)*scale).rounded())))
                var peak: Float = 0
                if let floats {
                    for i in index..<end { peak = max(peak,abs(floats[i])) }
                } else if let ints {
                    for i in index..<end { peak = max(peak,abs(Float(ints[i]))/32768) }
                }
                maximum = max(maximum,peak)
                let slot = tick % Self.capacity
                let old = mic ? micLevels[slot] : pcLevels[slot]
                let level = Level(tick:tick,peak:old.tick == tick ? max(peak,old.peak) : peak)
                if mic { micLevels[slot] = level } else { pcLevels[slot] = level }
                index = end
            }
        }
        return maximum
    }

    @MainActor func duplicate(mic: Bool, text: String, start: Double, end: Double) -> Bool {
        guard start.isFinite, end.isFinite, start >= 0, end < 1e9,
              end-start >= 0.8, end-start <= 30, text.utf8.count <= 2048 else { return false }
        let key = text.lowercased().filter { $0.isLetter || $0.isNumber }
        guard key.count >= 6 else { return false }
        let phrase = Phrase(mic:mic,key:key,start:start,end:end)
        if let index = recent.lastIndex(where: {
            $0.mic != mic && abs($0.start-start) <= 0.6 && abs($0.end-end) <= 0.75 &&
            $0.key == key && correlated(pc:mic ? $0 : phrase, mic:mic ? phrase : $0)
        }) {
            recent.remove(at:index)
            return true
        }
        if recent.count >= 64 { recent.removeFirst() }
        recent.append(phrase)
        return false
    }

    // Compare the shape of the volume envelope, independent of playback gain.
    // Copy just the relevant bins so correlation never blocks audio callbacks.
    private func correlated(pc: Phrase, mic: Phrase) -> Bool {
        let hz = Double(Self.rate)
        let first = Int(pc.start*hz), last = Int(pc.end*hz)
        let (x,y) = lock.withLock {
            func read(_ levels:[Level], _ range:Range<Int>) -> [Double] {
                range.map { tick in
                    guard tick >= 0 else { return -1 }
                    let level = levels[tick % Self.capacity]
                    return level.tick == tick ? Double(level.peak) : -1
                }
            }
            return (read(pcLevels,first..<last),read(micLevels,(first-5)..<(last+21)))
        }
        for lag in -5...20 {
            var n = 0.0, sx = 0.0, sy = 0.0, xx = 0.0, yy = 0.0, xy = 0.0
            for i in x.indices {
                let a = x[i], b = y[i+lag+5]
                let t = Double(first+i+lag)/hz
                guard a >= 0, b >= 0, t >= mic.start, t < mic.end else { continue }
                n += 1
                sx += a
                sy += b
                xx += a*a
                yy += b*b
                xy += a*b
            }
            guard n >= 35, n >= Double(x.count)*0.8, n >= (mic.end-mic.start)*hz*0.8,
                  sx > n*0.002, sy > n*0.002 else { continue }
            let vx = n*xx-sx*sx, vy = n*yy-sy*sy
            if vx > 0.04*sx*sx, vy > 0.04*sy*sy, n*xy-sx*sy >= 0.88*sqrt(vx*vy) { return true }
        }
        return false
    }
}
