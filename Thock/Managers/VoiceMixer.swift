import Foundation
import AudioToolbox
import os

/// Mixes the playing voices into the device's buffers.
///
/// The render callback runs on the device's realtime IO thread and must never wait on a lock
/// another thread holds, allocate, free or log. Voices therefore cross threads in three parts:
///  - Producers (play/enqueue, serialised by the output's lifecycle lock) keep every voice's
///    references (its PCMSound, latency id) in a fixed table of records, and publish a
///    plain-value VoiceRequest into a preallocated ring.
///  - The render thread takes requests and the published mix settings only when it gets the
///    handoff lock on the first try, otherwise it renders this block with what it has and
///    picks them up on the next. It owns the voice list, in preallocated storage.
///  - Voices that start or end become events the render thread hands back the same way. A
///    producer collects them, completes latency measurements and frees the records.
final class VoiceMixer {
    /// Voices mixed at once, a new voice past this takes the oldest one's place
    static let maxPolyphony = 64
    /// Voices admitted and not yet reported finished by the render thread. Bounds every ring, so
    /// none can overflow, a play() past it is dropped (only when the output stopped calling back).
    static let voiceRecordCapacity = 128

    private static let channelCount = Int(HALOutputUnit.channelCount)

    /// What the producer keeps of a voice while the render thread plays it
    struct VoiceRecord {
        let sound: PCMSound
        /// Pitch as a playback rate, 1 plays the sound as recorded
        let rate: Double
        let latencyId: UUID?
        let source: VolumeLevels.Source
        let position: SoundPosition?
        /// Admission order, the largest is the newest voice
        let sequence: UInt64
    }

    /// Plain values only, so handing one over never retains or releases. The pointers stay valid
    /// while the record keeps the PCMSound alive.
    struct VoiceRequest {
        let record: Int
        /// Interleaved stereo
        let samples: UnsafeBufferPointer<Float>
        /// Mono downmix, set when the voice should go through the spatial renderer
        let mono: UnsafeBufferPointer<Float>?
        let frameCount: Int
        /// Source frames consumed per output frame
        let step: Double
        /// Stereo gains on the dry path, (1, 1) unless panned for speakers
        let gains: (left: Float, right: Float)
        let source: VolumeLevels.Source
        let position: SoundPosition?

        /// The pitch rate scaled by the ratio of the sound's sample rate to the output's, so a
        /// 44.1 kHz pack is not sharp on a 48 kHz device. Matching rates return the pitch rate
        /// untouched, keeping the resampler's unity fast path exact.
        static func step(rate: Double, soundSampleRate: Double?, outputSampleRate: Double) -> Double {
            guard let soundSampleRate, soundSampleRate > 0, outputSampleRate > 0,
                  soundSampleRate != outputSampleRate else { return rate }
            return rate * soundSampleRate / outputSampleRate
        }
    }

    enum VoiceEvent {
        case started(record: Int, at: CFAbsoluteTime)
        case finished(record: Int)
    }

    private struct MixSettings {
        var levels: VolumeLevels
        var softClipping: Bool
    }

    // Producer state, guarded by producerLock
    /// The output's lifecycle lock, which serialises producers
    private let producerLock: NSRecursiveLock
    private var voiceRecords = [VoiceRecord?](repeating: nil, count: VoiceMixer.voiceRecordCapacity)
    private var freeVoiceRecords = Array((0..<VoiceMixer.voiceRecordCapacity).reversed())
    private var voiceSequence: UInt64 = 0

    // Handoff, guarded by handoffLock. Producers lock it, the render thread only tries it.
    private let handoffLock = OSAllocatedUnfairLock()
    private let pendingVoices = FixedRing<VoiceRequest>(capacity: VoiceMixer.voiceRecordCapacity)
    /// Each record yields at most a start and an end
    private let voiceEvents = FixedRing<VoiceEvent>(capacity: 2 * VoiceMixer.voiceRecordCapacity)
    private var publishedMix: MixSettings
    private var publishedRenderer: Unmanaged<SpatialRenderer>?
    private var clearVoicesRequested = false

    // Render state, touched by the render thread only, or by teardown once callbacks have stopped
    private struct Voice {
        let request: VoiceRequest
        var sourcePosition: Double = 0
        /// Spatial mixer input bus when rendered through HRTF
        var bus: Int?
        var reportedStart = false
    }
    private let voices = UnsafeMutablePointer<Voice>.allocate(capacity: VoiceMixer.maxPolyphony)
    private var voiceCount = 0
    /// Events not yet handed back, kept while the handoff lock was busy
    private let unpostedEvents = FixedRing<VoiceEvent>(capacity: 2 * VoiceMixer.voiceRecordCapacity)
    private var renderMix: MixSettings
    /// Kept alive by the spatial routing's strong reference, read without retaining it
    private var renderRenderer: Unmanaged<SpatialRenderer>?

    init(producerLock: NSRecursiveLock, softClipping: Bool) {
        self.producerLock = producerLock
        publishedMix = MixSettings(levels: VolumeLevels(master: 0.5), softClipping: softClipping)
        renderMix = MixSettings(levels: VolumeLevels(master: 0.5), softClipping: softClipping)
    }

    deinit {
        voices.deallocate()
    }

    // MARK: - Producer Side

    /// Volume levels the render thread takes on its next handoff
    func publish(levels: VolumeLevels) {
        handoffLock.lock()
        publishedMix.levels = levels
        handoffLock.unlock()
    }

    func publish(softClipping: Bool) {
        handoffLock.lock()
        publishedMix.softClipping = softClipping
        handoffLock.unlock()
    }

    /// Hands a renderer to a running output, the render thread takes it on its next handoff.
    /// The caller keeps it alive.
    func publish(renderer: SpatialRenderer) {
        handoffLock.lock()
        publishedRenderer = Unmanaged.passUnretained(renderer)
        handoffLock.unlock()
    }

    /// Swaps the renderer outright. Only while no render callback can run; the caller keeps it alive.
    func replaceRenderer(_ renderer: SpatialRenderer?) {
        handoffLock.lock()
        publishedRenderer = renderer.map { Unmanaged.passUnretained($0) }
        handoffLock.unlock()
        renderRenderer = renderer.map { Unmanaged.passUnretained($0) }
    }

    /// Takes a record for a new voice, after collecting the ones that ended. Nil when every
    /// record is waiting on the output, the voice is then dropped.
    func reserveRecord(sound: PCMSound, rate: Double, latencyId: UUID?, source: VolumeLevels.Source,
                       position: SoundPosition?) -> Int? {
        producerLock.lock()
        defer { producerLock.unlock() }
        // Ended voices give their records back first
        collectVoiceEvents()
        guard let record = freeVoiceRecords.popLast() else {
            Logger.audio.warning("Playback dropped: \(Self.voiceRecordCapacity) voices are waiting on the output")
            return nil
        }
        voiceSequence &+= 1
        voiceRecords[record] = VoiceRecord(sound: sound, rate: rate, latencyId: latencyId, source: source,
                                           position: position, sequence: voiceSequence)
        return record
    }

    /// Starts a reserved voice on the next callback
    func submit(_ request: VoiceRequest) {
        handoffLock.lock()
        // Always room: the ring holds as many requests as there are records
        pendingVoices.push(request)
        handoffLock.unlock()
    }

    /// Drops every voice around `stopOutput`, which must leave no render callback running (it
    /// stops or disposes the unit). Returns the newest voice's record when asked, to restart it.
    func stopPlayback(preservingLatestSound: Bool, stopOutput: () -> Void) -> VoiceRecord? {
        producerLock.lock()
        defer { producerLock.unlock() }
        collectVoiceEvents()
        // The records belong to this side, so the render thread cannot consume the one retained
        let latestSound = preservingLatestSound
            ? voiceRecords.compactMap { $0 }.max { $0.sequence < $1.sequence }
            : nil
        // Callbacks that still run while the unit stops play silence once they see this
        handoffLock.lock()
        clearVoicesRequested = true
        pendingVoices.removeAll()
        handoffLock.unlock()
        // Never hold the handoff lock across synchronous CoreAudio teardown
        stopOutput()
        resetVoices()
        return latestSound
    }

    /// Forgets every voice, record and event. Only while no render callback can run.
    private func resetVoices() {
        handoffLock.lock()
        clearVoicesRequested = false
        pendingVoices.removeAll()
        voiceEvents.removeAll()
        handoffLock.unlock()
        dropAllVoices()
        unpostedEvents.removeAll()
        for record in voiceRecords.indices {
            voiceRecords[record] = nil
        }
        freeVoiceRecords = Array((0..<Self.voiceRecordCapacity).reversed())
    }

    /// Takes the render thread's events: completes latency measurements and frees the records of
    /// voices that ended
    func collectVoiceEvents() {
        producerLock.lock()
        defer { producerLock.unlock() }
        while true {
            handoffLock.lock()
            let event = voiceEvents.pop()
            handoffLock.unlock()
            guard let event else { return }
            switch event {
            case let .started(record, time):
                if ENABLE_LATENCY_MEASUREMENT, let latencyId = voiceRecords[record]?.latencyId {
                    recordLatencyCheckpoint(latencyId, point: .playbackStarted, at: time)
                    completeLatencyMeasurement(latencyId)
                }
            case let .finished(record):
                if voiceRecords[record] != nil {
                    voiceRecords[record] = nil
                    freeVoiceRecords.append(record)
                }
            }
        }
    }

    /// Voices admitted and not yet reported ended, as of the last collect. Caller holds the
    /// producer lock.
    var outstandingRecords: Int {
        Self.voiceRecordCapacity - freeVoiceRecords.count
    }

    /// Voices still playing or waiting to, as far as the render thread has reported
    var outstandingVoiceCount: Int {
        producerLock.lock()
        defer { producerLock.unlock() }
        collectVoiceEvents()
        return outstandingRecords
    }

    /// Holds the handoff lock as a producer in the middle of publishing would, for tests
    func withHandoffLockHeld(_ body: () -> Void) {
        handoffLock.lock()
        defer { handoffLock.unlock() }
        body()
    }

    // MARK: - Render Side

    /// Fills one IO cycle. Runs on the device's realtime thread: no logging, no allocation, no
    /// lock it would wait for.
    ///
    /// The device decides how many frames a cycle asks for, which need not match its configured
    /// buffer size, so the cycle is rendered in blocks no larger than `blockFrames`, the size
    /// the spatial renderer's scratch buffers hold. A buffer list that is not the interleaved
    /// stereo layout set on the unit gets silence rather than samples in the wrong places.
    func fillOutput(_ ioData: UnsafeMutablePointer<AudioBufferList>?, frameCount: Int, blockFrames: Int) {
        guard let ioData else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(ioData)
        let channels = Self.channelCount
        let bytesPerFrame = channels * MemoryLayout<Float>.size

        guard buffers.count == 1, let data = buffers[0].mData,
              Int(buffers[0].mNumberChannels) == channels else {
            for buffer in buffers {
                if let bytes = buffer.mData {
                    memset(bytes, 0, Int(buffer.mDataByteSize))
                }
            }
            return
        }

        let byteSize = Int(buffers[0].mDataByteSize)
        let frames = min(max(frameCount, 0), byteSize / bytesPerFrame)
        let output = data.assumingMemoryBound(to: Float.self)
        let blockFrames = max(blockFrames, 1)
        var rendered = 0
        while rendered < frames {
            let block = min(blockFrames, frames - rendered)
            renderSamples(into: output + rendered * channels, frameCount: block)
            rendered += block
        }
        // Anything past the frames asked for would otherwise play what the buffer held before
        let renderedBytes = frames * bytesPerFrame
        if byteSize > renderedBytes {
            memset(data + renderedBytes, 0, byteSize - renderedBytes)
        }
    }

    /// Renders interleaved stereo PCM into the block the device is about to play. Realtime safe:
    /// it only tries the handoff lock, and everything it touches was allocated beforehand.
    func renderSamples(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int) {
        exchangeWithProducers()

        // Always clear, the device hands over the buffer with whatever it held before
        memset(outputBuffer, 0, frameCount * Self.channelCount * MemoryLayout<Float>.size)

        if let renderer = renderRenderer {
            renderer._withUnsafeGuaranteedRef {
                mixVoices(into: outputBuffer, frameCount: frameCount, renderer: $0)
            }
        } else {
            mixVoices(into: outputBuffer, frameCount: frameCount, renderer: nil)
        }

        // Sanitize the final mix, with soft clipping of finite peaks when the user asked for it
        // or when constant volume raised the master past unity and peaks would hard-clip.
        OutputLimiter.apply(to: outputBuffer, sampleCount: frameCount * Self.channelCount,
                            softClippingEnabled: renderMix.softClipping || renderMix.levels.requiresLimiting)
    }

    /// Render thread side of the handoff: new voices, mix settings and renderer in, events out.
    /// When a producer holds the lock this block goes ahead with what it already has.
    private func exchangeWithProducers() {
        guard handoffLock.lockIfAvailable() else { return }
        if clearVoicesRequested {
            clearVoicesRequested = false
            // Teardown resets the records once callbacks stop, these need no events
            dropAllVoices()
            unpostedEvents.removeAll()
        }
        if publishedRenderer?.toOpaque() != renderRenderer?.toOpaque() {
            // Buses belong to the renderer that handed them out, its voices continue dry
            for index in 0..<voiceCount {
                voices[index].bus = nil
            }
            renderRenderer = publishedRenderer
        }
        renderMix = publishedMix
        while let request = pendingVoices.pop() {
            admit(request)
        }
        // Fits: records bound the events, and producers empty the ring before admitting more
        while let event = unpostedEvents.pop() {
            voiceEvents.push(event)
        }
        handoffLock.unlock()
    }

    /// Appends a voice, taking the oldest one's place when every slot is playing
    private func admit(_ request: VoiceRequest) {
        if voiceCount == Self.maxPolyphony {
            finishVoice(at: 0)
        }
        var voice = Voice(request: request)
        if request.mono != nil, let position = request.position, let renderer = renderRenderer {
            // Without a free bus the voice takes its speaker pan
            voice.bus = renderer._withUnsafeGuaranteedRef { $0.acquireBus(position: position) }
        }
        (voices + voiceCount).initialize(to: voice)
        voiceCount += 1
    }

    /// Removes a voice keeping the rest in admission order, and reports it ended
    private func finishVoice(at index: Int) {
        if let bus = voices[index].bus, let renderer = renderRenderer {
            renderer._withUnsafeGuaranteedRef { $0.releaseBus(bus) }
        }
        unpostedEvents.push(.finished(record: voices[index].request.record))
        for slot in index..<(voiceCount - 1) {
            voices[slot] = voices[slot + 1]
        }
        voiceCount -= 1
    }

    private func dropAllVoices() {
        if let renderer = renderRenderer {
            for index in 0..<voiceCount {
                if let bus = voices[index].bus {
                    renderer._withUnsafeGuaranteedRef { $0.releaseBus(bus) }
                }
            }
        }
        voiceCount = 0
    }

    private func mixVoices(into outputBuffer: UnsafeMutablePointer<Float>, frameCount: Int, renderer: SpatialRenderer?) {
        // A renderer built for smaller buffers can't hold this block, its voices play dry instead
        let blockRenderer = renderer.flatMap { $0.maxFrames >= frameCount ? $0 : nil }
        // No voices and no spatial tails, the cleared buffer is the output
        guard voiceCount > 0 || !(blockRenderer?.isIdle ?? true) else { return }

        let levels = renderMix.levels
        let channels = Self.channelCount
        blockRenderer?.beginBlock(frames: frameCount)

        var index = 0
        while index < voiceCount {
            let voice = voices + index
            let request = voice.pointee.request
            // Report playback started on first render, the producer side completes the measurement
            if ENABLE_LATENCY_MEASUREMENT && !voice.pointee.reportedStart {
                voice.pointee.reportedStart = true
                unpostedEvents.push(.started(record: request.record, at: CFAbsoluteTimeGetCurrent()))
            }

            if let bus = voice.pointee.bus, let mono = request.mono, let blockRenderer {
                // Apply the source level before spatial mixing; master scales the shared output
                let sourceGain = levels.sourceGain(for: request.source)
                _ = Resampler.mix(
                    source: mono, channels: 1, frameCount: request.frameCount,
                    position: &voice.pointee.sourcePosition, rate: request.step,
                    into: blockRenderer.busInput(bus), outChannels: 1, outFrames: frameCount,
                    gains: (sourceGain, sourceGain)
                )
            } else {
                let gain = levels.gain(for: request.source)
                _ = Resampler.mix(
                    source: request.samples, channels: channels, frameCount: request.frameCount,
                    position: &voice.pointee.sourcePosition, rate: request.step,
                    into: outputBuffer, outChannels: channels, outFrames: frameCount,
                    gains: (request.gains.left * gain, request.gains.right * gain)
                )
            }

            if voice.pointee.sourcePosition >= Double(request.frameCount) {
                finishVoice(at: index)
            } else {
                index += 1
            }
        }

        blockRenderer?.render(frames: frameCount, into: outputBuffer, gain: levels.master * SpatialRenderer.calibrationGain)
    }
}
