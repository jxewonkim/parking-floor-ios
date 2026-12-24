import AppIntents
import Foundation

// ============================================================
// 단축어 / Siri에서 부를 수 있는 동작들
//
// 단축어 자동화 백업 설정 예:
// - "도착: 집" → 주차 추적 시작
// - "CarPlay: 연결 해제 시" → 주차 층 저장
// 앱을 화면에 띄우지 않고 백그라운드에서 실행됨
// ============================================================

struct StartTrackingIntent: AppIntent {
    static let title: LocalizedStringResource = "주차 추적 시작"
    static let description = IntentDescription("기압계·움직임 센서 기록을 시작해. 장소 도착 자동화에 연결해 줘.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let tracker = ParkingTracker.shared
        if tracker.isTracking { return .result(dialog: "이미 추적 중이야") }
        // 지금 근처(반경×2 안)에 등록된 장소가 있으면 그 장소로 기록
        let place = PlaceGeofence.nearestPlace(
            to: LocationService.shared.lastKnownLocation, in: ParkingStore.shared.places
        )
        tracker.start(reason: .shortcut, place: place)
        guard tracker.isTracking else { return .result(dialog: "추적을 시작하지 못했어") }
        let text = place.map { "\($0.name) 주차 추적을 시작했어" } ?? "주차 추적을 시작했어"
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct SaveParkingIntent: AppIntent {
    static let title: LocalizedStringResource = "주차 층 저장"
    static let description = IntentDescription("지금까지 기록으로 주차 층을 계산해서 저장해. CarPlay 연결 해제 자동화에 연결해 줘.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message: String
        switch ParkingTracker.shared.finish(trigger: .shortcut) {
        case .saved(let record):
            message = NotificationManager.title(for: record, placeName: ParkingStore.shared.place(id: record.placeID)?.name)
        case .noAltitude:
            message = "기압 데이터가 없어서 저장하지 못했어"
        case .notTracking:
            // 앱이 CarPlay 해제를 먼저 감지해서 이미 저장한 경우
            if let latest = ParkingStore.shared.latest, Date().timeIntervalSince(latest.parkedAt) < 180 {
                message = "이미 \(latest.floorLabel)로 저장했어"
            } else {
                message = "추적 중이 아니라서 저장할 기록이 없어"
            }
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct WhereDidIParkIntent: AppIntent {
    static let title: LocalizedStringResource = "주차 층 확인"
    static let description = IntentDescription("마지막으로 주차한 층을 알려줘.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let record = ParkingStore.shared.latest else {
            return .result(dialog: "아직 주차 기록이 없어")
        }
        let time = record.parkedAt.formatted(date: .omitted, time: .shortened)
        let title = NotificationManager.title(for: record, placeName: ParkingStore.shared.place(id: record.placeID)?.name)
        return .result(dialog: IntentDialog(stringLiteral: "\(title) (\(time))"))
    }
}

/// Siri 음성 명령 + 단축어 앱에 자동으로 보이게 등록
/// \(.applicationName) 자리에 앱 이름("어딨니내차")이 들어감
struct ParkingShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhereDidIParkIntent(),
            phrases: ["\(.applicationName) 몇 층이야", "\(.applicationName) 주차 층 알려줘"],
            shortTitle: "주차 층 확인",
            systemImageName: "car.fill"
        )
        AppShortcut(
            intent: StartTrackingIntent(),
            phrases: ["\(.applicationName) 추적 시작"],
            shortTitle: "추적 시작",
            systemImageName: "location.fill"
        )
        AppShortcut(
            intent: SaveParkingIntent(),
            phrases: ["\(.applicationName) 주차 저장"],
            shortTitle: "주차 저장",
            systemImageName: "parkingsign"
        )
    }
}
