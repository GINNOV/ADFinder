//
//  XCopyAudioEngine.swift
//  ADFinder
//

import AVFoundation
import Foundation

@MainActor
final class XCopyAudioEngine {
    var isEnabled: Bool = false {
        didSet {
            if !isEnabled {
                stop()
            }
        }
    }

    private let sampleRate: Double = 44_100
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var format: AVAudioFormat?

    private func ensureStarted() -> (AVAudioPlayerNode, AVAudioFormat)? {
        guard isEnabled else { return nil }
        if let engine, engine.isRunning, let player, let format {
            return (player, format)
        }
        guard let audioFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return nil
        }
        let newEngine = AVAudioEngine()
        let newPlayer = AVAudioPlayerNode()
        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: audioFormat)
        do {
            try newEngine.start()
            newPlayer.play()
            self.engine = newEngine
            self.player = newPlayer
            self.format = audioFormat
            return (newPlayer, audioFormat)
        } catch {
            // Silently ignore audio startup failures (e.g., headless CI or missing audio device).
            return nil
        }
    }

    func playStep(cylinder: Int) {
        guard let (player, format) = ensureStarted() else { return }
        let clampedCyl = max(0, min(79, cylinder))
        let baseFreq = 185.0 + Double(clampedCyl) * 0.95
        let duration = 0.013
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        var noiseSeed: UInt32 = UInt32(0x1357_2468 ^ (clampedCyl &* 2654435761))
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let env = exp(-t * 280.0)
            let clickEnv = exp(-t * 950.0)
            noiseSeed = noiseSeed &* 1664525 &+ 1013904223
            let noise = (Float(noiseSeed & 0xFFFF) / 32768.0) - 1.0
            let thump = sin(2.0 * .pi * baseFreq * t)
            samples[i] = Float((thump * 0.24 * env) + (Double(noise) * 0.16 * clickEnv))
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    func playVerifyTick() {
        guard let (player, format) = ensureStarted() else { return }
        let duration = 0.008
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let env = exp(-t * 420.0)
            samples[i] = Float(sin(2.0 * .pi * 920.0 * t) * 0.08 * env)
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    func playErrorBuzz() {
        guard let (player, format) = ensureStarted() else { return }
        let duration = 0.11
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = frameCount
        for i in 0..<Int(frameCount) {
            let t = Double(i) / sampleRate
            let gate: Double = (t < 0.045 || t > 0.062) ? 1.0 : 0.0
            let sq: Double = sin(2.0 * .pi * 140.0 * t) >= 0 ? 1.0 : -1.0
            samples[i] = Float(sq * 0.14 * gate)
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    func playComplete(success: Bool) {
        guard let (player, format) = ensureStarted() else { return }
        let notes: [Double] = success ? [440.0, 659.25] : [329.63, 261.63]
        let noteDuration = 0.075
        let totalFrames = AVAudioFrameCount(sampleRate * noteDuration * Double(notes.count))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames),
              let samples = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = totalFrames
        let framesPerNote = Int(sampleRate * noteDuration)
        for i in 0..<Int(totalFrames) {
            let noteIdx = min(notes.count - 1, i / max(1, framesPerNote))
            let localFrame = i - noteIdx * framesPerNote
            let t = Double(localFrame) / sampleRate
            let env = exp(-t * 22.0)
            let wave = sin(2.0 * .pi * notes[noteIdx] * t) >= 0 ? 1.0 : -1.0
            samples[i] = Float(wave * 0.10 * env)
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    func stop() {
        player?.stop()
        engine?.stop()
        engine = nil
        player = nil
        format = nil
    }
}
