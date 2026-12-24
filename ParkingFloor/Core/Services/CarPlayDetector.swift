import AVFoundation

/// CarPlay 연결 여부 확인
///
/// 공개 API로 CarPlay 연결을 직접 알 방법은 없어서, 소리 출력 경로(audio route)에
/// "차량 오디오(.carAudio)"가 있는지로 판단함. 유선/무선 CarPlay 모두 이 경로로 잡힘.
enum CarPlayDetector {
    static var isConnected: Bool {
        // outputs.contains { ... }: 출력 장치 목록 중 하나라도 조건을 만족하면 true
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio }
    }
}
