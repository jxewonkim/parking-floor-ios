import Foundation
import CoreLocation

/// 위치 권한 / 현재 위치 1회 조회 / 백그라운드 생존용 위치 추적을 담당
///
/// "생존용"인 이유: iOS는 백그라운드 앱을 금방 재우는데, 위치 추적 중인 앱은 깨워 둠.
/// 그래서 지하로 내려가는 몇 분 동안만 위치 추적을 켜서 기압계/IMU 기록이 끊기지 않게 함.
@MainActor
final class LocationService: NSObject, ObservableObject {
    static let shared = LocationService()

    @Published private(set) var authorization: CLAuthorizationStatus

    private let manager = CLLocationManager()
    private var backgroundSession: CLBackgroundActivitySession?
    private var onUpdate: ((CLLocation) -> Void)?
    // 현재 위치 1회 요청의 결과를 기다리는 대기표 (async/await 연결용)
    private var oneShot: CheckedContinuation<CLLocation, Error>?
    // "사용 중 허용"을 받은 직후 자동으로 "항상 허용"까지 요청할지
    private var wantsAlways = false

    override init() {
        authorization = .notDetermined
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        authorization = manager.authorizationStatus
    }

    var hasAlwaysAuthorization: Bool { authorization == .authorizedAlways }

    /// iOS가 마지막으로 알고 있던 위치 (새로 측정하지 않음)
    var lastKnownLocation: CLLocation? { manager.location }

    /// 권한 요청: 아직 안 물어봤으면 "사용 중 허용" → 이어서 "항상 허용"
    /// iOS는 처음부터 "항상"을 바로 못 물어보게 해서 두 단계로 나눔
    func requestAuthorization() {
        switch authorization {
        case .notDetermined:
            wantsAlways = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            manager.requestAlwaysAuthorization()
        default:
            break
        }
    }

    /// 집 위치 설정용: 지금 위치를 한 번만 받아옴
    func currentLocation() async throws -> CLLocation {
        // 이전 요청이 아직 안 끝났으면 취소 처리 후 새로 요청
        oneShot?.resume(throwing: CancellationError())
        return try await withCheckedThrowingContinuation { continuation in
            oneShot = continuation
            manager.requestLocation()
        }
    }

    /// 백그라운드 생존 모드 시작 (주차 추적 중에만)
    func startKeepAlive(onUpdate: @escaping (CLLocation) -> Void) {
        self.onUpdate = onUpdate
        // iOS 17+: 백그라운드에서도 위치 세션이 살아 있다고 시스템에 알림
        backgroundSession = CLBackgroundActivitySession()
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stopKeepAlive() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        backgroundSession?.invalidate()
        backgroundSession = nil
        onUpdate = nil
    }
}

// CLLocationManager가 결과를 알려주는 콜백들
// nonisolated: 시스템이 부르는 함수라 MainActor 표시를 떼고, 안에서 메인 스레드임을 확인 후 처리
// (매니저를 메인 스레드에서 만들었으므로 콜백도 메인 스레드로 옴)
extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            authorization = manager.authorizationStatus
            if wantsAlways && authorization == .authorizedWhenInUse {
                wantsAlways = false
                manager.requestAlwaysAuthorization()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            guard let location = locations.last else { return }
            if let continuation = oneShot {
                oneShot = nil
                continuation.resume(returning: location)
            }
            onUpdate?(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            // 지하에선 위치 실패가 정상이라 추적은 계속하고, 1회 요청만 실패 처리
            if let continuation = oneShot {
                oneShot = nil
                continuation.resume(throwing: error)
            }
        }
    }
}
