import Foundation
import AVFoundation
import CoreAudio

/// Ton podsłuchu własnego kluczowania (sidetone) w głośnikach / słuchawkach Maca. Radio przez USB w czasie
/// nadawania zwykle nie podaje dźwięku (FT-710), więc przy kluczowaniu linią DTR/RTS operator nie słyszał
/// swojego nadawania. Ton liczony z tego samego planu kluczowania co klucz (CWKeyer.schedule) - startuje razem z nim.
final class CWSidetone {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?

    func play(_ text: String, wpm: Double, pitch: Double, volume: Float, device: AudioDeviceID) {
        stop()
        let rate = 48_000.0
        let plan = CWKeyer.schedule(for: text, wpm: wpm)
        let total = Int(plan.reduce(0) { $0 + $1.1 } * rate) + 1
        guard total > 1, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let data = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(total)
        for i in 0..<total { data[i] = 0 }
        let ramp = Int(rate * 0.005)                           // 5 ms narastania - bez trzasków
        var position = 0
        for (on, seconds) in plan {
            let count = Int(seconds * rate)
            if on {
                for k in 0..<count where position + k < total {
                    var gain: Float = 1
                    if k < ramp { gain = Float(k) / Float(ramp) } else if count - k < ramp { gain = Float(count - k) / Float(ramp) }
                    data[position + k] = gain * 0.5 * Float(sin(2 * Double.pi * pitch * Double(position + k) / rate))
                }
            }
            position += count
        }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        do {
            if device != 0 { try engine.outputNode.auAudioUnit.setDeviceID(device) }
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.prepare()
            try engine.start()
        } catch {
            return
        }
        player.volume = volume
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        player.play()
        self.engine = engine
        self.player = player
    }

    func stop() {
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
    }
}
