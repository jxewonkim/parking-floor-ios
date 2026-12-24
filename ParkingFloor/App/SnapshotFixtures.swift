#if DEBUG
import Foundation

/// UI 스냅샷 테스트 전용 가짜 데이터. 릴리스 빌드엔 포함되지 않음
///
/// 실행 방법: 환경변수 PF_SNAPSHOT=<시나리오>로 앱을 띄우면 앱 시작 시 이 데이터로 채움
/// - home: 집 B3 확인됨 (가장 최근이 집)
/// - work: 회사 B2 확인 필요 (가장 최근이 회사)
/// - tracking: 집 근처 추적 중
/// - empty: 장소 없음
/// - confirm: 회사 기록 층 확인 화면
@MainActor
enum SnapshotFixtures {
    static func applyIfRequested() {
        guard let scenario = ProcessInfo.processInfo.environment["PF_SNAPSHOT"] else { return }
        let store = ParkingStore.shared
        guard scenario != "empty" else { return }

        // 좌표는 공개 지점으로 둔 예시 (집 = 서울역, 회사 = 서울시청)
        let home = Place(name: "집", kind: .home, latitude: 37.5547, longitude: 126.9707, radius: 200)
        let work = Place(name: "회사", kind: .work, latitude: 37.5665, longitude: 126.9780, radius: 200)
        store.addPlace(home)
        store.addPlace(work)

        let homeRecord = ParkingRecord(
            floor: 3, parkedAt: .now.addingTimeInterval(-(2 * 3600 + 17 * 60)), dropMeters: 10.7,
            rampCount: 3, imuConfirmedCount: 3, confidence: .high, reference: .ramps,
            placeID: home.id, latitude: 37.5550, longitude: 126.9712
        )
        let workRecord = ParkingRecord(
            floor: 2, parkedAt: .now.addingTimeInterval(-(20 * 3600)), dropMeters: 7.4,
            rampCount: 2, imuConfirmedCount: 1, confidence: .low, reference: .ramps,
            placeID: work.id, latitude: 37.5661, longitude: 126.9787
        )
        // 저장 순서 = 최신 순서. 홈 기본 선택은 "가장 최근 기록의 장소"
        if scenario == "work" || scenario == "confirm" {
            store.save(homeRecord)
            store.save(workRecord)
        } else {
            store.save(workRecord)
            store.save(homeRecord)
        }
        store.applyUserFloor(3, recordID: homeRecord.id)

        switch scenario {
        case "tracking": ParkingTracker.shared.showSnapshotTracking(place: home)
        case "confirm": AppRouter.shared.pendingConfirmRecordID = workRecord.id
        default: break
        }
    }
}
#endif
