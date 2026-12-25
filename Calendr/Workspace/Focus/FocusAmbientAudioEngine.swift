//
//  FocusAmbientAudioEngine.swift
//  Calendr
//
//  Zero-dependency local procedural ambient sound engine using public AVFoundation
//  (AVAudioEngine + AVAudioSourceNode). Synthesizes gentle rain, pink noise, and
//  brown noise on demand with smooth gain ramping and releases hardware when idle.
//  Public macOS APIs only.
//

import AVFoundation
import Foundation
import os

protocol FocusAmbientAudioPlaying: AnyObject {
    var activeSound: FocusAmbientSound { get }
    var isPlaying: Bool { get }
    func update(sound: FocusAmbientSound, volume: Double, shouldPlay: Bool)
    func stop()
}

/// Real-time procedural noise generator state shared across the audio render block.
/// Uses an unfair lock only for parameter swaps; sample synthesis is allocation-free.
private final class AmbientSynthesisState: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var targetSound: FocusAmbientSound = .off
    private var targetGain: Float = 0

    // Audio-thread DSP state (touched only from the AVAudioSourceNode render callback)
    private var currentGain: Float = 0
    private var rngState: UInt64 = 0x9E37_79B9_7F4A_7C15
    // Paul Kellet pink noise state
    private var b0: Float = 0
    private var b1: Float = 0
    private var b2: Float = 0
    private var b3: Float = 0
    private var b4: Float = 0
    private var b5: Float = 0
    private var b6: Float = 0
    // Brown noise & rain filter state
    private var brown: Float = 0
    private var rainLP1: Float = 0
    private var rainLP2: Float = 0
    private var dropletEnv: Float = 0

    func configure(sound: FocusAmbientSound, gain: Float) {
        os_unfair_lock_lock(&lock)
        targetSound = sound
        targetGain = max(0, min(1, gain))
        os_unfair_lock_unlock(&lock)
    }

    @inline(__always)
    private func nextWhite() -> Float {
        // xorshift64* — fast, deterministic, allocation-free
        var x = rngState
        x ^= x >> 12
        x ^= x << 25
        x ^= x >> 27
        rngState = x
        let bits = x &* 0x2545_F491_4F6C_DD1D
        let unit = Float(bits >> 40) / Float(1 << 24)
        return unit * 2.0 - 1.0
    }

    func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>) {
        os_unfair_lock_lock(&lock)
        let sound = targetSound
        let goalGain = targetGain
        os_unfair_lock_unlock(&lock)

        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        let rampStep: Float = 0.00025

        for frame in 0..<frameCount {
            if currentGain < goalGain {
                currentGain = min(goalGain, currentGain + rampStep)
            } else if currentGain > goalGain {
                currentGain = max(goalGain, currentGain - rampStep)
            }

            let sample: Float
            if currentGain <= 0.00001 || sound == .off {
                sample = 0
            } else {
                let white = nextWhite()
                switch sound {
                case .off:
                    sample = 0
                case .pinkNoise:
                    b0 = 0.99886 * b0 + white * 0.0555179
                    b1 = 0.99332 * b1 + white * 0.0750759
                    b2 = 0.96900 * b2 + white * 0.1538520
                    b3 = 0.86650 * b3 + white * 0.3104856
                    b4 = 0.55000 * b4 + white * 0.5329522
                    b5 = -0.7616 * b5 - white * 0.0168980
                    let pink = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.045
                    b6 = white * 0.115926
                    sample = pink * currentGain
                case .brownNoise:
                    brown = (brown + 0.02 * white) / 1.02
                    sample = max(-0.85, min(0.85, brown * 1.4)) * currentGain
                case .rain:
                    // Soft two-pole low-pass filtered noise with subtle random raindrop swells.
                    rainLP1 += 0.12 * (white - rainLP1)
                    rainLP2 += 0.06 * (rainLP1 - rainLP2)
                    if white > 0.996 {
                        dropletEnv = min(1.0, dropletEnv + 0.25)
                    }
                    dropletEnv *= 0.9985
                    let rain = (rainLP2 * 0.62 + rainLP1 * 0.18 + white * dropletEnv * 0.14) * 0.65
                    sample = rain * currentGain
                }
            }

            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                data[frame] = sample
            }
        }
    }
}

final class FocusAmbientAudioEngine: FocusAmbientAudioPlaying {

    private let synth = AmbientSynthesisState()
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var stopWorkItem: DispatchWorkItem?
    private(set) var activeSound: FocusAmbientSound = .off
    private(set) var isPlaying = false

    func update(sound: FocusAmbientSound, volume: Double, shouldPlay: Bool) {
        stopWorkItem?.cancel()
        stopWorkItem = nil

        let clampedVolume = Float(min(1.0, max(0.05, volume)))
        activeSound = sound

        guard shouldPlay, sound != .off else {
            fadeOutAndStop()
            return
        }

        synth.configure(sound: sound, gain: clampedVolume * 0.45)
        startEngineIfNeeded()
    }

    func stop() {
        stopWorkItem?.cancel()
        stopWorkItem = nil
        synth.configure(sound: .off, gain: 0)
        teardownEngine()
    }

    private func startEngineIfNeeded() {
        if let engine, engine.isRunning {
            isPlaying = true
            return
        }

        let audioEngine = engine ?? AVAudioEngine()
        let outputFormat = audioEngine.outputNode.outputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44_100
        let channels = max(1, min(2, outputFormat.channelCount))
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else {
            return
        }

        if sourceNode == nil {
            let synthRef = synth
            let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList in
                synthRef.render(frameCount: Int(frameCount), bufferList: audioBufferList)
                return noErr
            }
            audioEngine.attach(node)
            audioEngine.connect(node, to: audioEngine.mainMixerNode, format: format)
            self.sourceNode = node
        }

        do {
            try audioEngine.start()
            self.engine = audioEngine
            self.isPlaying = true
        } catch {
            NSLog("Margin ambient audio failed to start: %@", error.localizedDescription)
            teardownEngine()
        }
    }

    private func fadeOutAndStop() {
        guard isPlaying else { return }
        synth.configure(sound: activeSound, gain: 0)
        let work = DispatchWorkItem { [weak self] in
            self?.teardownEngine()
        }
        stopWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func teardownEngine() {
        engine?.stop()
        if let node = sourceNode {
            engine?.detach(node)
        }
        sourceNode = nil
        engine = nil
        isPlaying = false
    }

    deinit {
        stop()
    }
}
