import Foundation

func runHomePodAudioClockTests() throws {
    func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NakuAirPlayError.invalid("Audio clock test: "+message) }
    }
    let frames = NakuAirPlayAudioClock.frames
    var clock = NakuAirPlayAudioClock(ticks: 10_000, wall: 1_700_000_000, ticksPerSecond: 1e9)
    for _ in 0..<126 { clock.advance() }
    let expected = UInt64(Double(frames*126)/44100*1e9)+10_000
    try require(clock.deadline == expected, "deadline derives from total samples")
    let before = clock.frameCount
    let ordinary = clock.observeWake(ticks: clock.deadline+6_000_000, wall: 1_700_000_001)
    try require(!ordinary.reset && ordinary.lateness > NakuAirPlayAudioClock.lateThreshold,
                "5 ms lateness is observable without resetting RTP")
    let boundary = clock.observeWake(ticks: clock.deadline+250_000_000, wall: 1_700_000_001.5)
    try require(!boundary.reset, "exactly 250 ms keeps the reference's strict reset boundary")
    let resume = clock.deadline+300_000_000
    let recovered = clock.observeWake(ticks: resume, wall: 1_700_000_002)
    try require(recovered.reset && clock.deadline == resume && clock.frameCount == before && clock.syncWall == 1_700_000_002,
                "250 ms interruption reanchors NTP and deadlines, preserving contiguous RTP")
    clock.advance()
    try require(abs(clock.syncWall-(1_700_000_002+Double(frames)/44100)) < 1e-6,
                "post-recovery synchronization follows the same sample clock")

    let configuration = NakuAirPlayDriftBuffer.Configuration(targetMs: 15, maximumMs: 40, maxCorrectionPPM: 1000)
    func pcm(_ count: Int, left: Int16 = 8192, right: Int16 = -4096) -> Data {
        var result = Data(count: count*4)
        result.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            for frame in 0..<count {
                raw.storeBytes(of: left.littleEndian, toByteOffset: frame*4, as: Int16.self)
                raw.storeBytes(of: right.littleEndian, toByteOffset: frame*4+2, as: Int16.self)
            }
        }
        return result
    }
    NakuAirPlayDriftBuffer.prepare()
    let buffer = NakuAirPlayDriftBuffer(configuration: configuration)
    buffer.append(pcm(100))
    try require(buffer.read() == Data(repeating: 0, count: frames*4) && buffer.bufferedFrames == 100,
                "priming preserves incomplete source data")
    buffer.append(pcm(800))
    let first = buffer.read()
    try require(!buffer.isPriming && first.count == frames*4, "buffer starts only with configured headroom")
    try first.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        for frame in 48..<frames {
            let left = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame*4, as: Int16.self)))
            let right = Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame*4+2, as: Int16.self)))
            try require(abs(left-8192) <= 2 && abs(right+4096) <= 2, "FIR DC gain and stereo isolation")
        }
    }
    // A depleted queue must not jump from a live waveform straight to zero,
    // or from silence to full gain when the producer resumes.
    let concealed = buffer.read()
    func sample(_ data: Data, frame: Int, channel: Int = 0) -> Int {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            Int(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: frame*4+channel*2, as: Int16.self)))
        }
    }
    let fading = buffer.read()
    try require(abs(sample(fading, frame: 0)-sample(concealed, frame: frames-1)) < 256 &&
                sample(fading, frame: frames-1) == 0, "underrun ramps to silence")
    for _ in 0..<5 { _ = buffer.read() }
    try require(buffer.underruns == 1 && buffer.isPriming, "one starvation episode returns to priming")
    buffer.append(pcm(900))
    let recoveredPCM = buffer.read()
    try require(!buffer.isPriming, "starved source resumes with headroom")
    try require(abs(sample(recoveredPCM, frame: 0)) < 256 &&
                abs(sample(recoveredPCM, frame: frames-1)-8192) <= 2, "refill ramps back to full gain")
    let trim = NakuAirPlayDriftBuffer(configuration: configuration)
    trim.append(pcm(900))
    let beforeTrim = trim.read()
    trim.append(pcm(2400, left: -8192, right: 4096))
    let afterTrim = trim.read()
    try require(trim.droppedFrames > 0 &&
                abs(sample(afterTrim, frame: 0)-sample(beforeTrim, frame: frames-1)) < 256 &&
                abs(sample(afterTrim, frame: 0, channel: 1)-sample(beforeTrim, frame: frames-1, channel: 1)) < 256 &&
                abs(sample(afterTrim, frame: frames-1)+8192) <= 2 &&
                abs(sample(afterTrim, frame: frames-1, channel: 1)-4096) <= 2,
                "a stale queue trim joins both channels without a full-scale step")
    buffer.append(pcm(NakuAirPlayDriftBuffer.capacity*3))
    try require(buffer.bufferedFrames <= NakuAirPlayDriftBuffer.capacity && buffer.droppedFrames > 0,
                "large producer writes remain bounded and observable")
    _ = buffer.read()
    try require(buffer.bufferedFrames < Int(40*44.1), "overrun drops stale samples toward target")
    buffer.reset()
    try require(buffer.bufferedFrames == 0 && buffer.driftPPM == 0 && buffer.isPriming, "flush resets sample phase and controller")

    let ended = NakuAirPlayDriftBuffer(configuration: NakuAirPlaySender.systemCaptureBuffer)
    let silence = Data(count: frames*4)
    for tail in [51, 83, 121, 181, 306, 357, 0, 1, 351, 352, 375] {
        ended.append(pcm(frames*21 + tail))
        let live = ended.read()
        try require(live != silence, "ordinary playback started")
        ended.finishInput()
        ended.finishInput()
        for _ in 0..<24 { _ = ended.read() }
        try require(ended.isPriming && !ended.hasAudio && ended.bufferedFrames == 0 &&
                    ended.headroomMs == 0 && ended.underruns == 0 && ended.droppedFrames == 0 &&
                    ended.driftPPM == 0 && ended.read() == silence,
                    "clean stop drains final \(tail) frames just once without starvation, stale audio or extra delay")
    }
    ended.append(pcm(193))
    try require(ended.read() == silence, "live short writes wait for the next batch")
    ended.finishInput()
    let tailOnly = ended.read()
    try require(sample(tailOnly, frame: 80) > 7900 && abs(sample(tailOnly, frame: 192)) < 50 &&
                sample(tailOnly, frame: 193) == 0 && ended.bufferedFrames == 0,
                "even sub-packet sounds play with a tapered tail and zero padding")
    ended.append(pcm(frames*21, left: 0, right: 0))
    try require(ended.read() == silence, "next client never receives old FIR history")
    ended.reset()
    ended.append(pcm(frames*21))
    _ = ended.read()
    ended.finishInput()
    ended.append(pcm(frames*20, left: -8192))
    var joined = [Int]()
    for _ in 0..<23 {
        let packet = ended.read()
        joined += (0..<frames).map { sample(packet, frame: $0) }
    }
    try require(joined.first! > 7900 && joined.last! < -7900 &&
                zip(joined,joined.dropFirst()).allSatisfy { abs($1-$0) < 500 },
                "back-to-back opposite polarity clients join without a click or discarded queued audio")
    let lookahead = NakuAirPlayDriftBuffer(configuration: configuration)
    lookahead.append(pcm(frames*2+5))
    _ = lookahead.read()
    let wholePacket = lookahead.read()
    try require(lookahead.underruns == 0 && sample(wholePacket, frame: frames-1) > 7900,
                "a complete packet with only five future frames is still playable")
    _ = lookahead.read()
    try require(lookahead.underruns == 1, "a real active interruption still counts")

    // System capture may deliver eleven packet periods in a single burst.
    for (settings, shouldDrop) in [(configuration, true), (NakuAirPlaySender.systemCaptureBuffer, false)] {
        let burst = NakuAirPlayDriftBuffer(configuration: settings)
        burst.append(pcm(frames * 2))
        for tick in 0..<550 {
            if tick % 11 == 0 { burst.append(pcm(frames * 11)) }
            _ = burst.read()
        }
        try require((burst.droppedFrames > 0) == shouldDrop, "capture bursts reproduce old trimming and fit the system queue")
        if !shouldDrop { try require(burst.underruns == 0, "system queue stays fed between bursts") }
    }

    // A 144 ms producer burst can arrive while 100 ms of normal headroom
    // remains. Queue capacity/ceiling must not mistake it for stale audio.
    for (settings, ceiling) in [(configuration, 0.0), (NakuAirPlaySender.systemCaptureBuffer, 24.0)] {
        let recovery = NakuAirPlayDriftBuffer(configuration: settings)
        for outage in 1...5 {
            recovery.append(pcm(frames * (ceiling == 0 ? 3 : 24)))
            for _ in 0..<30 { _ = recovery.read() }
            try require(recovery.underruns == UInt64(outage), "starvation counted once per gap")
            try require(recovery.headroomMs == min(ceiling, 8*Double(outage-1)), "bounded adaptive priming")
        }
        if ceiling > 0 {
            recovery.append(pcm(frames*23))
            for _ in 0..<5000 { recovery.append(pcm(frames)); _ = recovery.read() }
            try require(recovery.headroomMs < ceiling && recovery.headroomMs > 0 && recovery.droppedFrames == 0,
                        "stable input decays the target without trimming samples")
        }
        recovery.reset()
        try require(recovery.headroomMs == 0, "headroom does not follow the next route")
    }

    let wideBurst = NakuAirPlayDriftBuffer(configuration: NakuAirPlaySender.systemCaptureBuffer)
    wideBurst.append(pcm(4410))
    for tick in 0..<1800 {
        if tick % 18 == 0 { wideBurst.append(pcm(frames * 18)) }
        _ = wideBurst.read()
    }
    try require(wideBurst.droppedFrames == 0 && wideBurst.underruns == 0,
                "144 ms producer bursts fit within normal queue headroom")

    let system = NakuAirPlayDriftBuffer(configuration: NakuAirPlaySender.systemCaptureBuffer)
    let delayedPackets = 17   // 136 ms capture interruption, then delivery from the shared ring.
    var didStart = false
    for period in 0..<400 {
        if period < 100 || period >= 100+delayedPackets {
            system.append(pcm(frames*(period == 100+delayedPackets ? delayedPackets+1 : 1)))
        }
        if !system.isPriming { didStart = true }
        _ = system.read()
    }
    try require(didStart && system.underruns == 0 && system.droppedFrames == 0,
                "system headroom absorbs a 136 ms delivery delay with no muted or skipped packet")

    // A counter alone cannot detect a phase jump or a muted packet. Feed a
    // known waveform in 48 kHz/512-frame callback-sized batches (470.4 after
    // conversion) and withhold input for 17 packet slots several times.
    let wave = NakuAirPlayDriftBuffer(configuration: NakuAirPlaySender.systemCaptureBuffer)
    let frequency = 997.0, amplitude = 12000.0
    let maxStep = Int(ceil(2*amplitude*sin(.pi*frequency/44100*1.001))) + 6
    var written = 0, previous: Int?, checkedPackets = 0
    for tick in 0..<1250 {
        if !(200..<217).contains(tick % 251) {
            let through = Int(floor(Double((tick+1)*frames)/470.4)*470.4)
            var signal = [Int16]()
            for t in written..<through {
                let value = Int16((amplitude*sin(2 * .pi * frequency * Double(t)/44100)).rounded())
                signal.append(value); signal.append(-value)
            }
            written = through
            wave.append(signal.withUnsafeBytes { Data($0) })
        }
        let packet = wave.read()
        if wave.isPriming { continue }
        var peak = 0, jump = 0, phaseError = 0
        for i in 0..<frames {
            let left = sample(packet, frame: i)
            phaseError = max(phaseError, abs(left+sample(packet, frame: i, channel: 1)))
            peak = max(peak, abs(left))
            if let previous { jump = max(jump, abs(previous-left)) }
            previous = left
        }
        try require(peak > 11800 && peak < 12100 && jump <= maxStep && phaseError <= 1,
                    "no muted packet, click or stereo imbalance across capture jitter")
        checkedPackets += 1
    }
    try require(checkedPackets > 1200 && wave.underruns == 0 && wave.droppedFrames == 0,
                "continuous waveform across repeated 136 ms capture delays")

    // Exercise the actual FIR/PI consumer against a deterministic source clock,
    // with fixed 352-frame deadlines and source clocks 300 ppm faster/slower.
    for ppm in [-300.0, 300.0] {
        let drift = NakuAirPlayDriftBuffer(configuration: configuration)
        drift.append(pcm(662))
        var fractional = 0.0
        for _ in 0..<15_000 {
            _ = drift.read()
            fractional += Double(frames)*(1+ppm*1e-6)
            let incoming = Int(fractional); fractional -= Double(incoming)
            drift.append(pcm(incoming))
        }
        try require(drift.underruns == 0 && drift.droppedFrames == 0 && abs(drift.driftPPM) <= 1000.001,
                    "bounded drift correction avoids periodic starvation or overruns")
        try require(abs(drift.driftPPM-ppm) < 100, "controller follows the source clock instead of repeatedly dropping packets")
        print("PASS source clock \(ppm) ppm -> correction \(drift.driftPPM) ppm, queue \(drift.bufferedFrames) frames")
    }
    print("PASS absolute deadlines, 5/250 ms timing boundaries, NTP reanchor, FIR stereo/DC gain, priming/underrun/overrun/reset, continuous source-clock drift")
}
