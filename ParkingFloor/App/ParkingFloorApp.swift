import SwiftUI
import UIKit

@main
struct ParkingFloorApp: App {
    // SwiftUI 앱에서 UIKit식 "앱 시작 시점" 콜백을 받기 위한 연결
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            HomeView()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// 앱이 켜질 때마다 실행 (사용자가 열었을 때 + 지오펜스로 백그라운드에서 깨어났을 때 모두)
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NotificationManager.shared.configure()
        // 네이버 지도 인증 실패(키 없음 등) 때 SDK 경고창 대신 조용히 회색 지도로
        MapAuth.shared.start()
        #if DEBUG
        // UI 스냅샷 테스트로 띄운 경우: 가짜 데이터만 채우고 실제 지오펜스는 건드리지 않음
        if ProcessInfo.processInfo.environment["PF_SNAPSHOT"] != nil {
            SnapshotFixtures.applyIfRequested()
            return true
        }
        #endif
        // 백그라운드로 깨어난 경우 여기서 바로 모니터를 다시 열어야 "장소 도착" 이벤트를 받을 수 있음
        PlaceGeofence.shared.activate()
        return true
    }
}
