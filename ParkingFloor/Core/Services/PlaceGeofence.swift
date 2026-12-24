import Foundation
import CoreLocation

/// 지오펜스 실제 등록을 맡는 쪽 (실기기: CLMonitor, 단위 테스트: 호출을 기록하는 가짜)
@MainActor
protocol GeofenceBackend: AnyObject {
    func identifiers() async -> [String]
    func add(_ place: Place, insideNow: Bool) async
    func remove(_ identifier: String) async
    /// 원 안으로 들어온 장소의 identifier를 계속 흘려보냄
    func enteredIdentifiers() async -> AsyncStream<String>
}

/// 장소(집 · 회사 …)마다 원을 걸어두고, 들어오면 그 장소로 주차 추적을 자동 시작
///
/// CLMonitor는 앱이 완전히 꺼져 있어도 원 안에 들어오는 순간 iOS가 앱을 백그라운드로 깨워줌
/// ("항상 허용" 위치 권한 필요). 깨어난 앱은 같은 이름으로 모니터를 다시 열어야 하므로 앱 시작 시 activate().
@MainActor
final class PlaceGeofence {
    static let shared = PlaceGeofence(backend: CLMonitorBackend(), store: .shared)

    private let backend: GeofenceBackend
    private let store: ParkingStore
    private var eventsTask: Task<Void, Never>?

    init(backend: GeofenceBackend, store: ParkingStore) {
        self.backend = backend
        self.store = store
    }

    /// 앱 시작 시: 저장된 장소와 등록된 원을 맞추고, "장소 도착" 이벤트를 계속 기다림
    func activate() {
        guard eventsTask == nil else { return }
        eventsTask = Task {
            await syncWithStore()
            // for await: 이벤트가 올 때마다 한 번씩 반복 (앱이 살아 있는 동안 계속 대기)
            for await identifier in await backend.enteredIdentifiers() {
                guard let place = store.places.first(where: { $0.id.uuidString == identifier }) else { continue }
                ParkingTracker.shared.start(reason: .geofence, place: place)
            }
        }
    }

    /// 저장된 장소 중 원이 없는 건 등록, 장소가 사라진 원은 해제 (재설치 · 이관 직후 대비)
    func syncWithStore() async {
        let registered = Set(await backend.identifiers())
        let wanted = Set(store.places.map(\.id.uuidString))
        for place in store.places where !registered.contains(place.id.uuidString) {
            await backend.add(place, insideNow: false)
        }
        for identifier in registered.subtracting(wanted) {
            await backend.remove(identifier)
        }
    }

    /// 장소 추가 + 원 등록
    /// - insideNow: 지금 그 원 안이면 true → 저장 직후 바로 추적이 켜지는 것을 막음
    func addPlace(_ place: Place, insideNow: Bool) async {
        store.addPlace(place)
        await backend.add(place, insideNow: insideNow)
    }

    /// 장소 수정 (위치 · 반경이 바뀌었을 수 있으니 원을 지우고 다시 등록)
    func updatePlace(_ place: Place, insideNow: Bool) async {
        store.updatePlace(place)
        await backend.remove(place.id.uuidString)
        await backend.add(place, insideNow: insideNow)
    }

    func removePlace(id: UUID) async {
        store.removePlace(id: id)
        await backend.remove(id.uuidString)
    }

    /// 지금 위치가 그 장소 원 안인지 (insideNow 계산용)
    static func isInside(_ place: Place, location: CLLocation?) -> Bool {
        guard let location else { return false }
        return location.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude)) <= place.radius
    }

    /// 지금 위치에서 반경×2 안에 있는 가장 가까운 장소 (단축어로 추적을 시작할 때 장소 연결용)
    static func nearestPlace(to location: CLLocation?, in places: [Place]) -> Place? {
        guard let location else { return nil }
        // (장소, 거리) 쌍으로 만든 뒤 반경×2 안인 것만 남기고 가장 가까운 것
        return places
            .map { ($0, location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))) }
            .filter { $0.1 <= $0.0.radius * 2 }
            .min { $0.1 < $1.1 }?
            .0
    }
}

/// 실제 CLMonitor(iOS 17+) 연결
@MainActor
final class CLMonitorBackend: GeofenceBackend {
    private static let monitorName = "ParkingFloorPlaces"
    // CLMonitor 생성은 비동기라서, 동시에 여러 번 만들지 않도록 생성 작업 자체를 보관
    private var monitorTask: Task<CLMonitor, Never>?

    private func monitor() async -> CLMonitor {
        if let monitorTask { return await monitorTask.value }
        let task = Task { await CLMonitor(Self.monitorName) }
        monitorTask = task
        return await task.value
    }

    func identifiers() async -> [String] {
        await monitor().identifiers
    }

    func add(_ place: Place, insideNow: Bool) async {
        let condition = CLMonitor.CircularGeographicCondition(center: place.coordinate, radius: place.radius)
        // assuming: 현재 상태를 미리 알려줌. "이미 안에 있음"이면 밖에 나갔다 다시 들어올 때만 이벤트 발생
        await monitor().add(condition, identifier: place.id.uuidString, assuming: insideNow ? .satisfied : .unsatisfied)
    }

    func remove(_ identifier: String) async {
        await monitor().remove(identifier)
    }

    func enteredIdentifiers() async -> AsyncStream<String> {
        let monitor = await monitor()
        // CLMonitor 이벤트 중 "원 안으로 들어옴(satisfied)"만 골라서 identifier로 흘려보냄
        return AsyncStream { continuation in
            let task = Task {
                do {
                    for try await event in await monitor.events where event.state == .satisfied {
                        continuation.yield(event.identifier)
                    }
                } catch {
                    // 모니터가 닫히는 경우 외엔 오지 않음 → 다음 실행 때 다시 연결
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
