import Foundation
import UserNotifications

/// 주차 알림 보내기 + 알림 버튼("맞아" / "B2였어" 등) 처리
///
/// 알림을 길게 누르면 나오는 버튼으로 층을 확인/수정하면, 그 결과가 층 보정 학습에 쓰임
@MainActor
final class NotificationManager: NSObject {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private static let confirmAction = "CONFIRM"
    // nonisolated: 알림 콜백(메인 스레드 밖)에서도 읽는 상수라 격리 표시를 뗌
    nonisolated private static let recordKey = "recordID"

    // 판정 층 · 장소의 지하 층수마다 버튼 구성이 달라서 조합마다 카테고리를 하나씩 만듦
    // 예: 지하 4층 장소에서 B3 판정 → [B3 맞아] [B1였어] [B2였어] [B4였어]
    private static func categoryID(floor: Int, basementCount: Int) -> String { "PARKED_\(floor)_OF_\(basementCount)" }
    private static func floorAction(_ floor: Int) -> String { "FLOOR_\(floor)" }
    /// 장소 추가 3단계에서 고를 수 있는 지하 층수 범위
    static let basementCountOptions = 3...6

    /// 앱 시작 시 1회: 알림 수신 담당 지정 + 버튼 종류 등록
    func configure() {
        center.delegate = self
        var categories = Set<UNNotificationCategory>()
        for basementCount in Self.basementCountOptions {
            for guessed in 0...basementCount {
                var actions = [UNNotificationAction(
                    identifier: Self.confirmAction, title: "\(FloorLabel.text(for: guessed)) 맞아", options: []
                )]
                // where: 판정 층은 "맞아" 버튼과 겹치니 빼고 나머지 층만 버튼으로
                for floor in 1...basementCount where floor != guessed {
                    actions.append(UNNotificationAction(
                        identifier: Self.floorAction(floor), title: "\(FloorLabel.text(for: floor))였어", options: []
                    ))
                }
                categories.insert(UNNotificationCategory(
                    identifier: Self.categoryID(floor: guessed, basementCount: basementCount),
                    actions: actions, intentIdentifiers: [], options: []
                ))
            }
        }
        center.setNotificationCategories(categories)
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// 알림 제목: 장소가 있으면 "집 B3에 주차했어", 없으면 "B3에 주차했어"
    /// nonisolated: 상태를 안 건드리는 순수 함수라 어디서든 부를 수 있게
    nonisolated static func title(for record: ParkingRecord, placeName: String?) -> String {
        guard let placeName, !placeName.isEmpty else { return "\(record.floorLabel)에 주차했어" }
        return "\(placeName) \(record.floorLabel)에 주차했어"
    }

    /// 주차 알림 보내기
    func notifyParked(_ record: ParkingRecord) {
        let place = ParkingStore.shared.place(id: record.placeID)
        let content = UNMutableNotificationContent()
        content.title = Self.title(for: record, placeName: place?.name)
        content.body = record.confidence == .high
            ? record.detailText
            : "\(record.detailText)\n확실하지 않아. 길게 눌러서 맞는 층을 골라줘."
        content.sound = .default
        content.categoryIdentifier = Self.categoryID(floor: record.floor, basementCount: place?.basementCount ?? 4)
        content.userInfo = [Self.recordKey: record.id.uuidString]
        // trigger: nil → 예약 없이 즉시 표시. 같은 identifier면 이전 주차 알림을 교체
        center.add(UNNotificationRequest(identifier: "parked", content: content, trigger: nil))
    }

    private func handle(actionID: String, recordID: UUID) {
        let store = ParkingStore.shared
        guard let record = store.history.first(where: { $0.id == recordID }) else { return }
        if actionID == UNNotificationDefaultActionIdentifier {
            // 알림 자체를 탭 → 앱이 열리면서 층 확인 화면으로
            AppRouter.shared.pendingConfirmRecordID = recordID
        } else if actionID == Self.confirmAction {
            store.applyUserFloor(record.floor, recordID: recordID)
        } else if actionID.hasPrefix("FLOOR_"), let floor = Int(actionID.dropFirst("FLOOR_".count)) {
            store.applyUserFloor(floor, recordID: recordID)
        }
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    /// 앱을 보고 있을 때도 배너를 띄움 (기본은 앱 사용 중이면 안 보여줌)
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// 알림 버튼을 눌렀을 때 (앱이 꺼져 있어도 백그라운드에서 잠깐 깨어나 실행됨)
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let actionID = response.actionIdentifier
        guard let idString = response.notification.request.content.userInfo[Self.recordKey] as? String,
              let recordID = UUID(uuidString: idString) else { return }
        await MainActor.run { handle(actionID: actionID, recordID: recordID) }
    }
}
