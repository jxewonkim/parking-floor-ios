import Foundation

enum Stats {
    /// 중앙값 (튀는 값 하나에 덜 흔들리는 대표값). 빈 배열이면 nil
    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        // 개수가 짝수면 가운데 두 값의 평균
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

// ============================================================
// [1] 지상 기준 높이 잡기 + 내려간 높이 계산
// ============================================================

struct ParkingAnalysis: Equatable {
    var dropMeters: Double
    var rampCount: Int           // 기압계로 센 주차장 램프 수
    var imuConfirmedCount: Int   // 그중 IMU 기울기로도 확인된 램프 수
    var reference: ReferenceSource
}

enum ParkingAnalyzer {
    /// 주차 직전까지 이어진 램프 묶음만 골라냄
    ///
    /// 예: 집 앞 도로의 내리막(10분 전) + 주차장 램프 3개(최근 2분) → 주차장 램프 3개만 반환
    /// - 마지막 램프가 주차 시점에서 maxGap초 이내여야 하고
    /// - 램프 사이 간격도 maxGap초 이내여야 같은 묶음으로 봄 (층에서 다음 램프까지 이동 시간)
    static func parkingChain(_ ramps: [Ramp], parkedAt: TimeInterval, maxGap: TimeInterval = 150) -> [Ramp] {
        guard let last = ramps.last, parkedAt - last.end <= maxGap else { return [] }
        var chain = [last]
        // 뒤에서부터 거꾸로 훑으며 간격이 짧은 램프만 앞에 붙임
        for ramp in ramps.dropLast().reversed() {
            guard chain[0].start - ramp.end <= maxGap else { break }
            chain.insert(ramp, at: 0)
        }
        return chain
    }

    /// 지상 기준 높이를 정하고, 거기서 몇 m 내려왔는지 계산
    ///
    /// 기준: 주차장 램프 묶음의 첫 램프 직전 높이. 램프가 없으면 추적 시작 높이.
    /// (GPS는 지하에서도 정확도 10m로 보고되는 경우가 있어서 기준으로 쓰지 않음 — 첫 실사용 기록에서 확인)
    static func analyze(
        ramps: [Ramp],
        motion: [MotionSample],
        parkedAt: TimeInterval,
        finalAltitude: Double,
        sessionStartAltitude: Double
    ) -> ParkingAnalysis {
        let chain = parkingChain(ramps, parkedAt: parkedAt)
        let reference = chain.first?.altitudeBefore ?? sessionStartAltitude
        // 램프마다 IMU 확인 결과가 true인 것만 셈 (판단 불가 nil은 확인 안 된 것으로)
        let confirmed = chain.filter { RampConfirmer.isConfirmed($0, samples: motion) == true }.count
        return ParkingAnalysis(
            // 음수(오히려 올라감)는 0으로: 지상 주차로 판정되게
            dropMeters: max(0, reference - finalAltitude),
            rampCount: chain.count,
            imuConfirmedCount: confirmed,
            reference: chain.isEmpty ? .sessionStart : .ramps
        )
    }
}

// ============================================================
// [2] 내려간 높이 → 몇 층인지 판정
// ============================================================

struct FloorEstimate: Equatable {
    var floor: Int
    var confidence: ParkingRecord.Confidence
}

/// 층 판정기. 장소마다 층고가 달라서, 호출하는 쪽이 그 장소의 지하 층수와 표본만 넣어줌
/// (장소 밖 수동 기록은 표본 없이 기본 3.5m)
struct FloorEstimator {
    var basementCount = 4
    /// 보정 표본이 하나도 없을 때 쓰는 기본 층고 (아파트 지하주차장 평균 근사)
    var defaultFloorHeight = 3.5
    var samples: [CalibrationSample] = []

    /// 층별 "이 정도 내려가면 이 층" 예상 높이
    ///
    /// - 표본이 있는 층: 그 층 표본들의 중앙값
    /// - 표본이 없는 층: 학습된 층고 × 층수 (표본이 아예 없으면 기본 3.5m)
    func expectedDrops() -> [Int: Double] {
        let basementSamples = samples.filter { (1...basementCount).contains($0.floor) }
        // 표본마다 "한 층당 몇 m" 계산 후 중앙값 → 이 주차장의 평균 층고
        let floorHeight = Stats.median(basementSamples.map { $0.dropMeters / Double($0.floor) }) ?? defaultFloorHeight

        var result: [Int: Double] = [0: 0]
        for floor in 1...basementCount {
            let measured = basementSamples.filter { $0.floor == floor }.map(\.dropMeters)
            result[floor] = Stats.median(measured) ?? Double(floor) * floorHeight
        }
        return result
    }

    /// 내려간 높이와 램프 수로 층을 판정
    ///
    /// - 층: 예상 높이가 가장 가까운 층 (기압 우선)
    /// - 신뢰도 high 조건 (셋 다):
    ///   1. 기압 램프 수 == 판정 층
    ///   2. 예상 높이와의 차이가 층 간격의 35% 이내
    ///   3. 모든 램프가 IMU 기울기로도 확인됨
    func estimate(dropMeters: Double, rampCount: Int, imuConfirmedCount: Int) -> FloorEstimate {
        let expected = expectedDrops()
        // sorted로 층 순서를 고정해서, 거리가 같을 때도 항상 같은 결과가 나오게 함
        let floors = expected.keys.sorted()
        let best = floors.min { abs(expected[$0]! - dropMeters) < abs(expected[$1]! - dropMeters) }!

        let allConfirmed = imuConfirmedCount == rampCount
        let isHigh = rampCount == best && isClose(dropMeters, to: best, expected: expected) && allConfirmed
        return FloorEstimate(floor: best, confidence: isHigh ? .high : .low)
    }

    /// 층 확인 화면에 보여줄 "왜 확실하지 않은지" 한 문장 (해당 사유가 여럿이면 첫 번째만)
    ///
    /// 순서: 램프 수 ≠ 판정 층 → 높이가 예상과 어긋남 → IMU로 확인 못 한 램프 있음
    /// - 반환: 셋 다 해당 없으면 nil
    func uncertaintyReason(dropMeters: Double, rampCount: Int, imuConfirmedCount: Int?, floor: Int) -> String? {
        let expected = expectedDrops()
        let drop = String(format: "%.1f", dropMeters)
        let label = FloorLabel.text(for: floor)
        if rampCount != floor {
            return "램프는 \(rampCount)개인데 내려간 높이가 \(drop)m라 \(label)인지 확실하지 않아"
        }
        if let floorExpected = expected[floor], !isClose(dropMeters, to: floor, expected: expected) {
            return "내려간 높이 \(drop)m가 \(label) 예상 \(String(format: "%.1f", floorExpected))m와 좀 달라"
        }
        if let imuConfirmedCount, imuConfirmedCount < rampCount {
            let missing = rampCount - imuConfirmedCount
            return missing == 1 ? "램프 하나는 기울기가 확인되지 않았어" : "램프 \(missing)개는 기울기가 확인되지 않았어"
        }
        return nil
    }

    /// 내려간 높이가 그 층 예상 높이와 충분히 가까운지
    /// 기준: 바로 위/아래 층과의 간격 중 작은 값의 35% 이내
    private func isClose(_ dropMeters: Double, to floor: Int, expected: [Int: Double]) -> Bool {
        guard let center = expected[floor] else { return false }
        let neighbors = [floor - 1, floor + 1].compactMap { expected[$0] }
        let gap = neighbors.map { abs($0 - center) }.min() ?? defaultFloorHeight
        return abs(center - dropMeters) <= gap * 0.35
    }
}
