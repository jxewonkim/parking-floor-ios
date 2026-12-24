import Foundation
import simd

/// IMU 샘플 하나 (10Hz로 쌓음)
struct MotionSample {
    var time: TimeInterval
    var gravity: SIMD3<Double>   // 폰 좌표계 중력 방향 (CMDeviceMotion.gravity)
    var rotationRate: Double     // 회전 속도 크기 (rad/s). 핸들을 꺾고 있으면 커짐
}

/// 기압계로 찾은 램프 구간에서 "차가 실제로 앞으로 기울었는지"를 IMU로 확인
///
/// 첫 실사용 기록에서 배운 점:
/// - 추적 시작 시점 자세를 평생 기준으로 쓰면, 시작이 경사였거나 U턴 중이면 평지에서도 5~16°로 틀어짐
/// - 층 사이 U턴 동안엔 원심력 때문에 iOS가 계산한 중력 방향도 기울어짐
///
/// 그래서 이렇게 판정:
/// - 기준 자세 = 그 램프 바로 앞뒤 평지 구간의 평균 자세 (램프마다 새로 잡음)
/// - 핸들을 꺾고 있는 샘플(회전 속도 큼)은 앞뒤 기준과 램프 구간 모두에서 제외
/// - 램프 가운데 구간 자세가 기준에서 3~25° 벗어나 있으면 확인 성공
enum RampConfirmer {
    /// 이보다 빨리 회전 중이면 그 샘플은 버림 (0.25 rad/s ≈ 초당 14°)
    static let maxRotationRate = 0.25
    /// 램프 앞뒤로 기준 자세를 모을 구간 길이
    static let baselineSeconds: TimeInterval = 8
    static let minSamples = 5
    static let tiltRange = 3.0...25.0
    /// 램프 앞 자세와 뒤 자세가 이만큼 다르면 거치대에서 폰을 뺐거나 각도를 바꾼 것 → 판단 보류
    static let maxBaselineShift = 10.0

    /// - 반환: true = 기울기 확인, false = 기울기 없음, nil = 데이터 부족/폰 움직임으로 판단 불가
    static func isConfirmed(_ ramp: Ramp, samples: [MotionSample]) -> Bool? {
        let steady = samples.filter { $0.rotationRate < maxRotationRate }
        let before = steady.filter { $0.time >= ramp.start - baselineSeconds && $0.time <= ramp.start - 0.5 }
        let after = steady.filter { $0.time >= ramp.end + 0.5 && $0.time <= ramp.end + baselineSeconds }
        // 기압계 반응 지연을 피해 램프 가운데 50% 구간만 사용
        let quarter = (ramp.end - ramp.start) / 4
        let during = steady.filter { $0.time >= ramp.start + quarter && $0.time <= ramp.end - quarter }

        guard during.count >= minSamples, before.count + after.count >= minSamples,
              let duringPose = meanDirection(during),
              let baseline = meanDirection(before + after) else { return nil }

        // 앞뒤 평지 자세가 서로 크게 다르면 기준을 믿을 수 없음
        if let beforePose = meanDirection(before), let afterPose = meanDirection(after),
           before.count >= minSamples, after.count >= minSamples,
           angleDegrees(beforePose, afterPose) > maxBaselineShift {
            return nil
        }
        return tiltRange.contains(angleDegrees(duringPose, baseline))
    }

    /// 여러 중력 벡터의 평균 방향 (단위벡터). 비어 있으면 nil
    private static func meanDirection(_ samples: [MotionSample]) -> SIMD3<Double>? {
        guard !samples.isEmpty else { return nil }
        // reduce: 모든 벡터를 하나로 더함
        let sum = samples.reduce(SIMD3<Double>.zero) { $0 + simd_normalize($1.gravity) }
        return simd_normalize(sum)
    }

    static func angleDegrees(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        // 부동소수 오차로 내적이 1을 살짝 넘으면 acos가 NaN이 되므로 -1~1로 자름
        acos(min(1, max(-1, simd_dot(a, b)))) * 180 / .pi
    }
}
