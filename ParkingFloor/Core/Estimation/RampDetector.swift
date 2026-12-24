import Foundation

/// 감지된 내리막 램프 한 구간 (기압계 높이 그래프의 "계단" 하나)
struct Ramp: Equatable, Codable {
    var start: TimeInterval      // 하강이 시작된 시각
    var end: TimeInterval        // 다시 평평해진 시각
    var altitudeBefore: Double   // 램프 직전 높이 (m, 추적 시작점 기준 상대값)
    var altitudeAfter: Double    // 램프 통과 후 높이
    var drop: Double { altitudeBefore - altitudeAfter }
}

/// 기압계 높이만 보고 "계단처럼 뚝 떨어진 구간"을 램프로 셈
///
/// 실제 주차 기록(B3)에서 확인한 모양:
/// - 평지: 높이가 ±0.05m 안에서 거의 일정
/// - 램프: 7~10초 동안 3.5m 정도가 초당 0.4~0.6m 속도로 떨어짐
///
/// 판정 규칙:
/// 1. 최근 3초 동안 초당 0.2m 이상 내려가면 → 램프 시작
/// 2. 최근 3초 동안 초당 0.06m 미만으로 느려지면 → 램프 끝
/// 3. 시작 직전 높이 - 끝 높이가 2m 이상이어야 램프로 인정 (도로의 완만한 내리막, 기압 흔들림 제외)
struct RampDetector {
    var window: TimeInterval = 3
    var startRate = 0.2          // m/s
    var endRate = 0.06           // m/s
    var minDrop = 2.0            // m
    /// 이보다 길게 계속 내려가면 일단 끊어서 한 구간으로 처리 (나선형 램프나 긴 내리막 도로 대비)
    var maxDuration: TimeInterval = 45
    /// 시작/끝 시각을 찾을 때 "같은 높이"로 볼 허용 오차
    var levelTolerance = 0.1

    private(set) var ramps: [Ramp] = []

    private var history: [(time: TimeInterval, altitude: Double)] = []
    private var current: (start: TimeInterval, altitudeBefore: Double)?

    /// 기압계 높이 샘플 하나 처리 (약 1Hz로 들어옴)
    mutating func process(time: TimeInterval, altitude: Double) {
        history.append((time, altitude))
        // 최근 60초만 보관 (램프 시작 전 높이를 찾는 데 충분)
        while let first = history.first, time - first.time > 60 { history.removeFirst() }

        // 3초 전 높이가 있어야 하강 속도를 계산할 수 있음 (추적 직후 3초는 건너뜀)
        guard let past = recordedAltitude(at: time - window) else { return }
        // 양수 = 내려가는 중 (초당 몇 m)
        let descentRate = (past - altitude) / window

        if let ramp = current {
            if descentRate < endRate || time - ramp.start > maxDuration {
                close(ramp, time: time, altitude: altitude)
            }
        } else if descentRate >= startRate {
            // 하강 시작 직전 높이 = 3~6초 전 구간의 최고점 (기압 흔들림으로 살짝 낮게 잡히는 것 방지)
            let beforeWindow = history.filter { $0.time >= time - window - 3 && $0.time <= time - window }
            let before = beforeWindow.map(\.altitude).max() ?? past
            // 실제 하강 시작 시각 = 그 최고점 높이 근처에 마지막으로 있었던 시각
            let start = history.last { $0.altitude >= before - levelTolerance }?.time ?? time - window
            current = (start, before)
        }
    }

    /// 추적을 끝낼 때, 아직 하강 중으로 표시된 구간을 지금 높이로 마무리
    mutating func flush(time: TimeInterval, altitude: Double) {
        if let ramp = current { close(ramp, time: time, altitude: altitude) }
    }

    private mutating func close(_ ramp: (start: TimeInterval, altitudeBefore: Double), time: TimeInterval, altitude: Double) {
        current = nil
        guard ramp.altitudeBefore - altitude >= minDrop else { return }
        // 실제로 평평해진 시각 = 최근 3초 안에서 지금 높이에 처음 도달한 시각
        let end = history.first { $0.time >= time - window && abs($0.altitude - altitude) <= levelTolerance }?.time ?? time
        ramps.append(Ramp(start: ramp.start, end: end, altitudeBefore: ramp.altitudeBefore, altitudeAfter: altitude))
    }

    /// 주어진 시각 직전에 기록된 높이. 그 시각보다 오래된 기록이 없으면 nil
    private func recordedAltitude(at time: TimeInterval) -> Double? {
        history.last { $0.time <= time }?.altitude
    }
}
