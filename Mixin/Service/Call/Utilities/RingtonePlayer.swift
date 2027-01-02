import Foundation
import AVFoundation.AVFAudio

@MainActor
final class RingtonePlayer {
    
    enum Ringtone {
        case incoming
        case outgoing
    }
    
    private var incomingPlayer: AVAudioPlayer?
    private var outgoingPlayer: AVAudioPlayer?
    
    func play(ringtone: Ringtone) {
        stop()
        let audioSession = AudioSession.shared.avAudioSession
        let options: AVAudioSession.CategoryOptions = [
            .duckOthers, .allowBluetoothHFP, .allowBluetoothA2DP, .allowAirPlay,
        ]
        let player: AVAudioPlayer?
        switch ringtone {
        case .incoming:
            try? audioSession.setCategory(.playback, mode: .default, options: options)
            if incomingPlayer == nil, let url = R.file.callCaf() {
                incomingPlayer = makePlayer(contentsOf: url)
            }
            player = incomingPlayer
        case .outgoing:
            try? audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: options)
            if outgoingPlayer == nil, let url = R.file.ringtone_outgoingCaf() {
                outgoingPlayer = makePlayer(contentsOf: url)
            }
            player = outgoingPlayer
        }
        if let player {
            player.currentTime = 0
            player.play()
        }
    }
    
    func stop() {
        incomingPlayer?.stop()
        outgoingPlayer?.stop()
    }
    
    private func makePlayer(contentsOf url: URL) -> AVAudioPlayer? {
        guard let player = try? AVAudioPlayer(contentsOf: url) else {
            return nil
        }
        player.numberOfLoops = -1
        player.volume = 1
        return player
    }
    
}
