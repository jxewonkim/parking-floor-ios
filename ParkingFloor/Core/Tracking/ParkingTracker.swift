import Foundation
import Combine
import CoreLocation
import CoreMotion
import AVFoundation
import simd

/// 주차 추적의 총괄: 센서 켜기 → 기록 → CarPlay 해제 시 층 판정·저장·알림 → 센서 끄기
///
/// 흐름:
/// 1. start(): 집 근처 도착(지오펜스) / 단축어 / 수동 버튼으로 시작
/// 2. 기압계(약 1Hz)로 높이 → RampDetector가 계단(램프)을 셈. IMU(10Hz)는 쌓아 뒀다가 램프 기울기 확인용
/// 3. 2초마다 CarPlay 연결 상태를 확인, "연결 → 해제"로 바뀌면 finish()
/// 4. finish(): 지상 기준 높이 결정 → 내려간 높이 → 층 판정 → 저장 + 알림
@MainActor
final class ParkingTracker: ObservableObject {
    static let shared = ParkingTracker()

    enum StartReason: String {
        case geofence = "집 근처 도착"
        case shortcut = "단축어"
        case manual = "수동"
    }

    enum FinishTrigger: String {
        case carPlay = "CarPlay 해제"
        case shortcut = "단축어"
        case manual = "수동"
    }

    enum FinishOutcome {
        case saved(ParkingRecord)
        case notTracking
        case noAltitude
    }

    // 화면에 보여줄 실시간 상태
    @Published private(set) var isTracking = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var startReason: StartReason?
    @Published private(set) var activePlace: Place?   // 지금 추적 중인 장소 (홈 알약 기본 선택 · 기록 연결)
    @Published private(set) var liveAltitude: Double = 0
    @Published private(set) var rampCount = 0
    @Published private(set) var imuConfirmedCount = 0
    @Published private(set) var carPlayConnected = CarPlayDetector.isConnected
    @Published private(set) var lastMessage: String?

    private let altimeter = CMAltimeter()
    private let motion = CMMotionManager()
    private let location = LocationService.shared
    private let store = ParkingStore.shared

    private var rampDetector = RampDetector()
    private var motionSamples: [MotionSample] = []
    private var trace = TraceRecorder()
    private var altitudeSamples: [(time: TimeInterval, altitude: Double)] = []
    private var currentAltitude: Double?
    private var sessionStartAltitude: Double?
    private var lastGPSAccuracy: Double?   // 기록 파일 참고용 (판정엔 안 씀)
    private var pinLocation = GoodLocationKeeper()   // 주차 핀 좌표 (정확도 50m 이내 마지막 값)
    private var sawCarPlay = false
    private var pollTimer: Timer?
    private var routeObserver: NSObjectProtocol?

    // 주차를 안 하고 지나가는 경우 배터리 보호용 자동 종료 시간
    // CarPlay가 한 번도 안 잡힌 세션(걸어서 귀가 등)은 더 빨리 끔
    private static let timeoutWithCarPlay: TimeInterval = 25 * 60
    private static let timeoutWithoutCarPlay: TimeInterval = 10 * 60

    private var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    // ============================================================
    // [1] 추적 시작
    // ============================================================

    /// - place: 어느 장소 근처에서 시작했는지 (지오펜스 · 단축어). 수동 시작이면 nil일 수 있음
    func start(reason: StartReason, place: Place? = nil) {
        guard !isTracking else { return }
        guard CMAltimeter.isRelativeAltitudeAvailable() else {
            lastMessage = "이 기기에선 기압계를 쓸 수 없어"
            return
        }
        resetSession()
        isTracking = true
        startedAt = .now
        startReason = reason
        activePlace = place
        carPlayConnected = CarPlayDetector.isConnected
        sawCarPlay = carPlayConnected

        // 백그라운드에서 앱이 잠들지 않도록 위치 추적을 같이 켬
        location.startKeepAlive { [weak self] location in
            self?.lastGPSAccuracy = location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil
            self?.pinLocation.consider(location)
        }

        // 기압계: 추적 시작 시점을 0m로 두고 상대 높이를 알려줌
        // to: .main → 콜백이 메인 스레드로 오므로 assumeIsolated로 MainActor 코드 실행
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { self?.handleAltitude(data.relativeAltitude.doubleValue) }
        }

        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 0.1   // 10Hz
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                MainActor.assumeIsolated { self?.handleMotion(data) }
            }
        }

        // 2초마다 CarPlay 상태 + 시간 초과 확인 (route 변경 알림을 놓쳐도 잡히게 이중 확인)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCarPlayStatus() }
        }

        lastMessage = "\(reason.rawValue)로 추적 시작"
    }

    // ============================================================
    // [2] 센서 데이터 처리
    // ============================================================

    private func handleAltitude(_ altitude: Double) {
        let time = now
        currentAltitude = altitude
        if sessionStartAltitude == nil { sessionStartAltitude = altitude }
        altitudeSamples.append((time, altitude))
        // 주차 직전 높이 계산엔 최근 1분이면 충분
        while let first = altitudeSamples.first, time - first.time > 60 { altitudeSamples.removeFirst() }
        liveAltitude = altitude

        rampDetector.process(time: time, altitude: altitude)
        if rampDetector.ramps.count != rampCount { rampCount = rampDetector.ramps.count }
    }

    private func handleMotion(_ data: CMDeviceMotion) {
        let time = now
        let gravity = SIMD3(data.gravity.x, data.gravity.y, data.gravity.z)
        let rotation = simd_length(SIMD3(data.rotationRate.x, data.rotationRate.y, data.rotationRate.z))
        motionSamples.append(MotionSample(time: time, gravity: gravity, rotationRate: rotation))
        // 최근 15분만 보관 (주차장 램프 묶음 확인엔 충분, 메모리 약 0.5MB)
        if let first = motionSamples.first, time - first.time > 15 * 60 {
            motionSamples.removeFirst(min(600, motionSamples.count))
        }

        guard let altitude = currentAltitude else { return }
        trace.record(time: time, altitude: altitude, rampCount: rampCount, imuConfirmed: imuConfirmedCount,
                     gravity: gravity, rotationRate: rotation, carPlay: carPlayConnected, gpsAccuracy: lastGPSAccuracy)
    }

    /// 감지된 램프들을 IMU로 다시 확인 (램프 뒤 8초 데이터까지 필요해서 2초마다 갱신)
    private func refreshIMUConfirmations() {
        let confirmed = rampDetector.ramps.filter { RampConfirmer.isConfirmed($0, samples: motionSamples) == true }.count
        if confirmed != imuConfirmedCount { imuConfirmedCount = confirmed }
    }

    // ============================================================
    // [3] CarPlay 해제 감지 / 시간 초과
    // ============================================================

    private func tick() {
        refreshCarPlayStatus()
        if isTracking { refreshIMUConfirmations() }
        guard isTracking, let startedAt else { return }
        let limit = sawCarPlay ? Self.timeoutWithCarPlay : Self.timeoutWithoutCarPlay
        if Date().timeIntervalSince(startedAt) > limit {
            cancel(message: "주차 없이 시간이 지나서 추적을 멈췄어")
        }
    }

    /// CarPlay 상태 갱신. 추적 중에 "연결됨 → 해제"가 되면 주차로 판단하고 저장
    func refreshCarPlayStatus() {
        #if DEBUG
        // 스냅샷 화면은 가짜 상태 그대로 두기 (시뮬레이터엔 CarPlay가 없어서 바로 "해제"로 저장돼 버림)
        if isSnapshotFrozen { return }
        #endif
        let connected = CarPlayDetector.isConnected
        let wasConnected = carPlayConnected
        carPlayConnected = connected
        guard isTracking else { return }
        if connected { sawCarPlay = true }
        if wasConnected && !connected {
            finish(trigger: .carPlay)
        }
    }

    // ============================================================
    // [4] 주차 확정: 층 판정 → 저장 → 알림
    // ============================================================

    @discardableResult
    func finish(trigger: FinishTrigger) -> FinishOutcome {
        guard isTracking else { return .notTracking }
        guard let current = currentAltitude, let startAltitude = sessionStartAltitude else {
            stopSensors()
            lastMessage = "기압 데이터가 없어서 저장하지 못했어"
            return .noAltitude
        }
        let time = now
        rampDetector.flush(time: time, altitude: current)

        // 시동 끄기 직전 1~8초 높이의 중앙값을 최종 높이로
        // (문을 여닫을 때 실내 기압이 순간적으로 튀는 걸 피하려고 직전 1초는 제외)
        let settled = altitudeSamples.filter { $0.time >= time - 8 && $0.time <= time - 1 }.map(\.altitude)
        let finalAltitude = Stats.median(settled) ?? current

        let analysis = ParkingAnalyzer.analyze(
            ramps: rampDetector.ramps, motion: motionSamples, parkedAt: time,
            finalAltitude: finalAltitude, sessionStartAltitude: startAltitude
        )
        // 장소마다 층고가 달라서 그 장소의 지하 층수 · 표본만 사용
        let estimate = FloorEstimator(
            basementCount: activePlace?.basementCount ?? 4, samples: store.samples(for: activePlace?.id)
        ).estimate(dropMeters: analysis.dropMeters, rampCount: analysis.rampCount,
                   imuConfirmedCount: analysis.imuConfirmedCount)

        let record = ParkingRecord(
            floor: estimate.floor, parkedAt: .now, dropMeters: analysis.dropMeters,
            rampCount: analysis.rampCount, imuConfirmedCount: analysis.imuConfirmedCount,
            confidence: estimate.confidence, reference: analysis.reference,
            placeID: activePlace?.id,
            latitude: pinLocation.best?.coordinate.latitude,
            longitude: pinLocation.best?.coordinate.longitude
        )
        store.save(record)
        NotificationManager.shared.notifyParked(record)
        trace.save(summary: String(
            format: "%@ drop=%.2f ramps=%d imu=%d ref=%@ conf=%@ trigger=%@",
            record.floorLabel, analysis.dropMeters, analysis.rampCount, analysis.imuConfirmedCount,
            analysis.reference.rawValue, estimate.confidence.rawValue, trigger.rawValue
        ))

        stopSensors()
        lastMessage = "\(record.floorLabel) 저장 (\(trigger.rawValue))"
        return .saved(record)
    }

    /// 저장 없이 추적 중단
    func cancel(message: String = "추적을 취소했어") {
        guard isTracking else { return }
        trace.save(summary: "cancelled: \(message)")
        stopSensors()
        lastMessage = message
    }

    // ============================================================
    // [5] 정리
    // ============================================================

    private func stopSensors() {
        altimeter.stopRelativeAltitudeUpdates()
        motion.stopDeviceMotionUpdates()
        location.stopKeepAlive()
        pollTimer?.invalidate()
        pollTimer = nil
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
        routeObserver = nil
        isTracking = false
        startedAt = nil
        startReason = nil
        activePlace = nil
    }

    private func resetSession() {
        rampDetector = RampDetector()
        motionSamples = []
        trace.reset()
        altitudeSamples = []
        currentAltitude = nil
        sessionStartAltitude = nil
        lastGPSAccuracy = nil
        pinLocation = GoodLocationKeeper()
        liveAltitude = 0
        rampCount = 0
        imuConfirmedCount = 0
    }

    #if DEBUG
    /// UI 스냅샷 테스트 전용: 센서 없이 "추적 중" 화면 상태만 채움 (릴리스 빌드엔 없음)
    func showSnapshotTracking(place: Place?) {
        isTracking = true
        startedAt = .now.addingTimeInterval(-192)
        startReason = .geofence
        activePlace = place
        liveAltitude = -7.1
        rampCount = 2
        imuConfirmedCount = 2
        carPlayConnected = true
        isSnapshotFrozen = true
    }

    private var isSnapshotFrozen = false
    #endif
}

/// 주차 핀 좌표 고르기: 정확도 50m 이내인 위치 중 가장 마지막 것
/// (지하로 들어가면 GPS가 흐려지므로, 마지막으로 믿을 만했던 지점 = 주차장 입구 근처)
struct GoodLocationKeeper {
    static let maxAccuracy: CLLocationAccuracy = 50
    private(set) var best: CLLocation?

    mutating func consider(_ location: CLLocation) {
        // 음수 정확도 = 위치 무효
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.maxAccuracy else { return }
        best = location
    }
}
