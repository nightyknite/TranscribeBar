import AVFoundation

@main struct EchoCheck {
    @MainActor static func main() throws {
        let file = try AVAudioFile(forReading:URL(fileURLWithPath:CommandLine.arguments[1]))
        let audio = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(file.length))!
        try file.read(into:audio)
        let fmt = audio.format
        let size = Int(fmt.sampleRate/50)
        precondition(fmt.channelCount == 1 && Double(size)*50 == fmt.sampleRate)
        let count = min(Int(audio.frameLength)/size,250)
        precondition(count > 100)
        let frames = (0..<count).map { i -> AVAudioPCMBuffer in
            let frame = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:UInt32(size))!
            frame.frameLength = UInt32(size)
            frame.floatChannelData![0].update(from:audio.floatChannelData![0]+i*size,count:size)
            return frame
        }
        // 110 ms delay, attenuation, a small reflection and a noise floor.
        let echoes = (0..<count).map { i -> AVAudioPCMBuffer in
            let frame = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:UInt32(size))!
            frame.frameLength = UInt32(size)
            let data = audio.floatChannelData![0]
            for j in 0..<size {
                let k = i*size+j
                let direct = data[max(0,k-size/2)] * 0.22
                let reflected = data[max(0,k-size*5/4)] * 0.04
                frame.floatChannelData![0][j] = direct + reflected + (j%2 == 0 ? 0.0005 : -0.0005)
            }
            return frame
        }
        let filter = EchoFilter()
        let text = "次回の会議は火曜日に決定しました。"
        let duration = Double(count)/50
        @MainActor func feed(_ time:Double, unrelated:Bool = false) {
            for i in frames.indices {
                let t = time + Double(i)/50
                filter.observe(frames[i],mic:false,time:t)
                filter.observe(unrelated ? frames[count-i-1] : echoes[i],mic:true,time:t+0.1)
            }
        }
        @MainActor func match(_ time:Double, _ mic:Bool, _ value:String) -> Bool {
            let t = time + (mic ? 0.1 : 0)
            return filter.duplicate(mic:mic,text:value,start:t,end:t+duration)
        }
        feed(0)
        precondition(!match(0,false,text) && match(0,true,String(text.dropLast())))
        precondition(!match(0,true,"はい") && !match(0,false,"はい"))
        precondition(!match(0,false,text) && !match(0,false,text))
        precondition(!match(0,true,"次回の会議は水曜日に決定しました。"))
        feed(10,unrelated:true)
        precondition(!match(10,true,text) && !match(10,false,text))
        precondition(!match(20,true,text) && !match(20,false,text))
        feed(60)
        precondition(!match(0,true,text)) // expired bins must not match
        let iterations = Int(ceil(7200/duration))
        for i in 0..<iterations {
            let time = 120+Double(i)*duration
            feed(time)
            let micFirst = i.isMultiple(of:2)
            precondition(!match(time,micFirst,text))
            precondition(match(time,!micFirst,text))
            precondition(!match(time,true,"マイク側の別の発言"))
        }
        print("Dual input seconds",duration*Double(iterations),"echo pairs",iterations)
    }
}
