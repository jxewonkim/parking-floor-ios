import XCTest
import simd
@testable import ParkingFloor

// 실제 센서 없이, 가짜/실제 주행 데이터로 판정 로직이 맞게 동작하는지 확인

/// 실제 주차 기록 (정답 B3, 사용자 확인). 기록 파일의 (경과 초, 상대 높이 m)
/// 이 기록에서 옛 IMU 방식은 램프를 2개로 셌음 → 기압 방식은 3개를 세야 함
enum RealTrace {
    static let b3: [(time: Double, altitude: Double)] = [
        (0.0, 0.00), (0.6, 0.00), (1.1, -0.05), (1.7, -0.05), (2.3, -0.11), (2.9, -0.20),
        (3.5, -0.20), (4.1, -0.27), (4.7, -0.27), (5.3, -0.32), (5.9, -0.32), (6.5, -0.32),
        (7.1, -0.35), (7.7, -0.35), (8.3, -0.35), (8.9, -0.33), (9.5, -0.33), (10.1, -0.31),
        (10.7, -0.31), (11.3, -0.27), (11.9, -0.27), (12.5, -0.23), (13.1, -0.16), (13.7, -0.16),
        (14.3, -0.09), (14.9, -0.09), (15.5, -0.01), (16.1, -0.01), (16.7, 0.07), (17.3, 0.14),
        (17.9, 0.14), (18.5, 0.17), (19.1, 0.17), (19.7, 0.18), (20.3, 0.18), (20.9, 0.18),
        (21.5, 0.16), (22.1, 0.16), (22.7, 0.04), (23.3, 0.04), (23.9, -0.18), (24.5, -0.18),
        (25.1, -0.50), (25.7, -0.91), (26.3, -0.91), (26.9, -1.42), (27.5, -1.42), (28.1, -1.96),
        (28.7, -1.96), (29.3, -2.45), (29.9, -2.87), (30.5, -2.87), (31.1, -3.18), (31.7, -3.18),
        (32.3, -3.38), (32.9, -3.38), (33.5, -3.46), (34.1, -3.48), (34.7, -3.48), (35.3, -3.48),
        (35.9, -3.48), (36.5, -3.49), (37.1, -3.49), (37.7, -3.49), (38.2, -3.49), (38.8, -3.49),
        (39.4, -3.49), (40.0, -3.49), (40.6, -3.49), (41.2, -3.49), (41.8, -3.49), (42.4, -3.49),
        (43.0, -3.49), (43.6, -3.49), (44.2, -3.49), (44.8, -3.48), (45.4, -3.48), (46.0, -3.48),
        (46.6, -3.48), (47.2, -3.48), (47.8, -3.48), (48.4, -3.48), (49.0, -3.53), (49.6, -3.69),
        (50.2, -3.69), (50.8, -4.03), (51.4, -4.03), (52.0, -4.53), (52.6, -4.53), (53.2, -5.17),
        (53.8, -5.81), (54.4, -5.81), (55.0, -6.37), (55.6, -6.37), (56.2, -6.74), (56.8, -6.74),
        (57.4, -6.96), (58.0, -7.03), (58.6, -7.03), (59.2, -7.05), (59.8, -7.05), (60.4, -7.05),
        (60.9, -7.05), (61.5, -7.06), (62.1, -7.06), (62.7, -7.06), (63.3, -7.06), (63.9, -7.06),
        (64.5, -7.06), (65.1, -7.06), (65.7, -7.05), (66.3, -7.05), (66.9, -7.04), (67.5, -7.03),
        (68.1, -7.03), (68.7, -7.02), (69.3, -7.02), (69.9, -7.02), (70.5, -7.02), (71.1, -7.02),
        (71.7, -7.03), (72.3, -7.03), (72.9, -7.03), (73.5, -7.03), (74.1, -7.03), (74.7, -7.03),
        (75.2, -7.03), (75.8, -7.02), (76.4, -7.02), (77.0, -7.02), (77.6, -7.02), (78.2, -7.01),
        (78.8, -7.01), (79.4, -7.01), (80.0, -7.01), (80.6, -7.01), (81.2, -7.02), (81.8, -7.02),
        (82.4, -7.02), (83.0, -7.02), (83.6, -7.02), (84.2, -7.05), (84.8, -7.05), (85.4, -7.25),
        (86.0, -7.25), (86.6, -7.64), (87.2, -7.64), (87.8, -8.18), (88.4, -8.81), (89.0, -8.81),
        (89.6, -9.45), (90.2, -9.45), (90.8, -9.98), (91.4, -9.98), (92.0, -10.32), (92.6, -10.51),
        (93.2, -10.51), (93.8, -10.61), (94.4, -10.61), (94.9, -10.66), (95.5, -10.66), (96.1, -10.67),
        (96.7, -10.67), (97.3, -10.67), (97.9, -10.67), (98.5, -10.67), (99.1, -10.67), (99.7, -10.67),
        (100.3, -10.67), (100.9, -10.68), (101.5, -10.68), (102.1, -10.68), (102.7, -10.68), (103.3, -10.68),
        (103.9, -10.68), (104.5, -10.67), (105.1, -10.67), (105.7, -10.67), (106.3, -10.67), (106.9, -10.67),
        (107.5, -10.67), (108.1, -10.67), (108.7, -10.68), (109.3, -10.69), (109.9, -10.69), (110.5, -10.69),
        (111.1, -10.69), (111.7, -10.69), (112.3, -10.69), (112.8, -10.69), (113.4, -10.69), (114.0, -10.69),
        (114.6, -10.69), (115.2, -10.69), (115.8, -10.69), (116.4, -10.69), (117.0, -10.69), (117.6, -10.68),
        (118.2, -10.68), (118.8, -10.68), (119.4, -10.68), (120.0, -10.69), (120.6, -10.69), (121.2, -10.69),
        (121.8, -10.69), (122.4, -10.69), (123.0, -10.69), (123.6, -10.69), (124.2, -10.70), (124.8, -10.70),
        (125.4, -10.70), (126.0, -10.70), (126.6, -10.70), (127.2, -10.71), (127.8, -10.71), (128.4, -10.71),
        (129.0, -10.71), (129.6, -10.71), (130.2, -10.71), (130.8, -10.71), (131.4, -10.71), (132.0, -10.71),
        (132.6, -10.71), (133.2, -10.71), (133.8, -10.71), (134.4, -10.72), (135.0, -10.72), (135.6, -10.73),
        (136.2, -10.73), (136.8, -10.73), (137.4, -10.73), (138.0, -10.74), (138.6, -10.74),
    ]
}

final class RampDetectorTests: XCTestCase {
    /// segments = [(지속 초, 초당 높이 변화 m/s)]를 1Hz 기압 샘플로 만들어 넣음
    private func run(_ segments: [(duration: Double, climb: Double)]) -> RampDetector {
        var detector = RampDetector()
        var time = 0.0
        var altitude = 0.0
        for segment in segments {
            for _ in 0..<Int(segment.duration) {
                time += 1
                altitude += segment.climb
                detector.process(time: time, altitude: altitude)
            }
        }
        return detector
    }

    func test_realB3TraceFindsThreeRamps() {
        var detector = RampDetector()
        for sample in RealTrace.b3 { detector.process(time: sample.time, altitude: sample.altitude) }
        XCTAssertEqual(detector.ramps.count, 3)
        // 램프마다 한 층(약 3.5m)씩 내려감
        for ramp in detector.ramps { XCTAssertEqual(ramp.drop, 3.6, accuracy: 0.4) }
    }

    func test_realB3TraceIsJudgedB3() {
        var detector = RampDetector()
        for sample in RealTrace.b3 { detector.process(time: sample.time, altitude: sample.altitude) }
        let last = RealTrace.b3.last!
        let analysis = ParkingAnalyzer.analyze(
            ramps: detector.ramps, motion: [], parkedAt: last.time,
            finalAltitude: last.altitude, sessionStartAltitude: 0
        )
        XCTAssertEqual(analysis.rampCount, 3)
        let estimate = FloorEstimator().estimate(
            dropMeters: analysis.dropMeters, rampCount: analysis.rampCount, imuConfirmedCount: analysis.imuConfirmedCount
        )
        XCTAssertEqual(estimate.floor, 3)
    }

    func test_gentleRoadSlopeIsNotARamp() {
        // 완만한 도로 내리막: 초당 0.1m씩 20초 (2m) → 하강 속도가 느려서 램프 아님
        let detector = run([(10, 0), (20, -0.1), (10, 0)])
        XCTAssertTrue(detector.ramps.isEmpty)
    }

    func test_shortDipIsNotARamp() {
        // 빠르지만 1.5m만 내려감 (과속방지턱 지나 살짝 내려가는 진입로 등) → 2m 미만이라 제외
        let detector = run([(10, 0), (3, -0.5), (10, 0)])
        XCTAssertTrue(detector.ramps.isEmpty)
    }

    func test_uphillIsNotARamp() {
        let detector = run([(10, 0), (8, 0.45), (10, 0)])
        XCTAssertTrue(detector.ramps.isEmpty)
    }

    func test_flushClosesRampWhenParkedRightAfter() {
        // 램프 끝나고 1초 만에 시동 끔 → 아직 "평평해짐" 판정 전이라 flush로 마무리
        var detector = run([(10, 0), (8, -0.45), (1, 0)])
        XCTAssertTrue(detector.ramps.isEmpty)
        detector.flush(time: 20, altitude: -3.6)
        XCTAssertEqual(detector.ramps.count, 1)
    }
}

final class RampConfirmerTests: XCTestCase {
    /// 거치대 각도 60°에 차 경사(pitch)를 더한 중력 벡터
    private func gravity(pitch degrees: Double, mount: Double = 60) -> SIMD3<Double> {
        let radians = (mount + degrees) * .pi / 180
        return SIMD3(0, -cos(radians), -sin(radians))
    }

    /// 10Hz IMU 샘플 생성: pitchAt(시각) → 경사각, rotationAt(시각) → 회전 속도
    private func samples(from: Double, to: Double, pitch: (Double) -> Double, rotation: (Double) -> Double = { _ in 0 },
                         mount: (Double) -> Double = { _ in 60 }) -> [MotionSample] {
        stride(from: from, to: to, by: 0.1).map {
            MotionSample(time: $0, gravity: gravity(pitch: pitch($0), mount: mount($0)), rotationRate: rotation($0))
        }
    }

    private let ramp = Ramp(start: 20, end: 28, altitudeBefore: 0, altitudeAfter: -3.5)

    func test_rampWithForwardTiltIsConfirmed() {
        let data = samples(from: 0, to: 50, pitch: { (20...28).contains($0) ? 8 : 0 })
        XCTAssertEqual(RampConfirmer.isConfirmed(ramp, samples: data), true)
    }

    func test_noTiltDuringRampIsNotConfirmed() {
        let data = samples(from: 0, to: 50, pitch: { _ in 0 })
        XCTAssertEqual(RampConfirmer.isConfirmed(ramp, samples: data), false)
    }

    func test_turningBeforeRampDoesNotSkewBaseline() {
        // 램프 직전 U턴: 원심력 때문에 중력 방향이 15° 틀어지지만 회전 속도가 커서 제외돼야 함
        let data = samples(
            from: 0, to: 50,
            pitch: { t in (20...28).contains(t) ? 8 : ((13...19).contains(t) ? 15 : 0) },
            rotation: { t in (13...19).contains(t) ? 0.6 : 0 }
        )
        XCTAssertEqual(RampConfirmer.isConfirmed(ramp, samples: data), true)
    }

    func test_phoneTakenOffMountIsUndecided() {
        // 램프 도중 폰을 거치대에서 빼서 손에 듦 → 앞뒤 자세가 크게 달라 판단 보류(nil)
        let data = samples(from: 0, to: 50, pitch: { _ in 0 }, mount: { $0 < 24 ? 60 : 140 })
        XCTAssertNil(RampConfirmer.isConfirmed(ramp, samples: data))
    }
}

final class ParkingAnalyzerTests: XCTestCase {
    private func ramp(_ start: Double, _ before: Double) -> Ramp {
        Ramp(start: start, end: start + 6, altitudeBefore: before, altitudeAfter: before - 3.5)
    }

    func test_onlyRampsNearParkingFormTheChain() {
        // 600초 전 동네 내리막 + 주차 직전 램프 2개 → 주차장 램프 2개만, 기준은 첫 주차장 램프 직전 높이
        let ramps = [ramp(100, 5), ramp(700, 0), ramp(760, -3.5)]
        let result = ParkingAnalyzer.analyze(
            ramps: ramps, motion: [], parkedAt: 820, finalAltitude: -7.1, sessionStartAltitude: 8
        )
        XCTAssertEqual(result.rampCount, 2)
        XCTAssertEqual(result.reference, .ramps)
        XCTAssertEqual(result.dropMeters, 7.1, accuracy: 0.01)
    }

    func test_noRampsMeansGroundLevelFromSessionStart() {
        let result = ParkingAnalyzer.analyze(
            ramps: [], motion: [], parkedAt: 500, finalAltitude: -0.3, sessionStartAltitude: 0
        )
        XCTAssertEqual(result.reference, .sessionStart)
        XCTAssertEqual(result.rampCount, 0)
        XCTAssertEqual(FloorEstimator().estimate(dropMeters: result.dropMeters, rampCount: 0, imuConfirmedCount: 0).floor, 0)
    }
}

final class FloorEstimatorTests: XCTestCase {
    private func sample(_ floor: Int, _ drop: Double) -> CalibrationSample {
        CalibrationSample(recordID: UUID(), floor: floor, dropMeters: drop, date: .now)
    }

    func test_defaultFloorHeightWithoutCalibration() {
        let estimator = FloorEstimator()
        XCTAssertEqual(estimator.estimate(dropMeters: 10.2, rampCount: 3, imuConfirmedCount: 3),
                       FloorEstimate(floor: 3, confidence: .high))
        XCTAssertEqual(estimator.estimate(dropMeters: 0.4, rampCount: 0, imuConfirmedCount: 0).floor, 0)
    }

    func test_rampMismatchLowersConfidence() {
        let estimate = FloorEstimator().estimate(dropMeters: 10.4, rampCount: 2, imuConfirmedCount: 2)
        XCTAssertEqual(estimate.floor, 3)
        XCTAssertEqual(estimate.confidence, .low)
    }

    func test_unconfirmedRampLowersConfidence() {
        // 기압은 완벽해도 IMU로 확인 못 한 램프가 있으면 "확인 필요"
        let estimate = FloorEstimator().estimate(dropMeters: 10.6, rampCount: 3, imuConfirmedCount: 2)
        XCTAssertEqual(estimate, FloorEstimate(floor: 3, confidence: .low))
    }

    func test_calibrationOverridesDefaultHeights() {
        // 이 주차장은 B1이 유독 깊음 (5.5m), 이후 층은 3m 간격
        let estimator = FloorEstimator(samples: [sample(1, 5.5), sample(1, 5.7), sample(2, 8.6), sample(3, 11.5)])
        // 기본 3.5m 기준이면 B2(7.0)에 가깝지만, 학습값으론 B1(5.6)
        XCTAssertEqual(estimator.estimate(dropMeters: 6.3, rampCount: 1, imuConfirmedCount: 1).floor, 1)
        XCTAssertEqual(estimator.estimate(dropMeters: 11.0, rampCount: 3, imuConfirmedCount: 3).floor, 3)
    }

    func test_unseenFloorUsesLearnedFloorHeight() {
        // B1·B2만 학습됨 (층당 약 4m) → B4 예상은 16m 근처여야 함
        let estimator = FloorEstimator(samples: [sample(1, 4.0), sample(2, 8.0)])
        XCTAssertEqual(estimator.expectedDrops()[4]!, 16, accuracy: 0.01)
        XCTAssertEqual(estimator.estimate(dropMeters: 15.2, rampCount: 4, imuConfirmedCount: 4).floor, 4)
    }
}
