import XCTest
import CoreLocation
@testable import ParkingFloor

// 리디자인(장소 여러 개)에서 새로 생긴 동작 확인

/// 테스트마다 비어 있는 별도 저장소 (실제 App Group 데이터는 건드리지 않음)
private func isolatedDefaults(_ name: String = UUID().uuidString) -> UserDefaults {
    let defaults = UserDefaults(suiteName: "test.\(name)")!
    defaults.removePersistentDomain(forName: "test.\(name)")
    return defaults
}

private func makeRecord(floor: Int, drop: Double, placeID: UUID? = nil) -> ParkingRecord {
    ParkingRecord(floor: floor, parkedAt: .now, dropMeters: drop, rampCount: floor, imuConfirmedCount: floor,
                  confidence: .high, reference: .ramps, placeID: placeID)
}

final class StoreMigrationTests: XCTestCase {
    func test_legacyHomeBecomesHomePlaceAndOwnsOldData() throws {
        // 리디자인 전 형식: 집 위치 하나 + 장소 없는 기록 · 표본
        let defaults = isolatedDefaults()
        let old = makeRecord(floor: 3, drop: 10.7)
        let sample = CalibrationSample(recordID: old.id, floor: 3, dropMeters: 10.7, date: .now)
        defaults.set(try JSONEncoder().encode(["latitude": 37.5, "longitude": 127.0, "radius": 200.0]), forKey: "homeLocation")
        defaults.set(try JSONEncoder().encode(old), forKey: ParkingStore.Key.latest)
        defaults.set(try JSONEncoder().encode([old]), forKey: ParkingStore.Key.history)
        defaults.set(try JSONEncoder().encode([sample]), forKey: ParkingStore.Key.samples)

        let store = ParkingStore(defaults: defaults)

        XCTAssertEqual(store.places.count, 1)
        let home = try XCTUnwrap(store.places.first)
        XCTAssertEqual(home.name, "집")
        XCTAssertEqual(home.kind, .home)
        XCTAssertEqual(home.latitude, 37.5)
        XCTAssertEqual(home.longitude, 127.0)
        XCTAssertEqual(home.radius, 200)
        XCTAssertEqual(store.latest?.placeID, home.id)
        XCTAssertEqual(store.history.map(\.placeID), [home.id])
        XCTAssertEqual(store.calibrationSamples.map(\.placeID), [home.id])
        XCTAssertNil(defaults.data(forKey: "homeLocation"))

        // 다시 열어도 장소가 두 번 생기지 않음 (이관은 1회)
        XCTAssertEqual(ParkingStore(defaults: defaults).places.map(\.id), [home.id])
    }
}

final class PerPlaceEstimationTests: XCTestCase {
    func test_eachPlaceLearnsItsOwnFloorHeight() throws {
        let store = ParkingStore(defaults: isolatedDefaults())
        let home = Place(name: "집", kind: .home, latitude: 37.5, longitude: 127.0, radius: 200)
        let work = Place(name: "회사", kind: .work, latitude: 37.56, longitude: 126.97, radius: 200)
        store.addPlace(home)
        store.addPlace(work)
        let homeRecord = makeRecord(floor: 3, drop: 10.7, placeID: home.id)
        let workRecord = makeRecord(floor: 3, drop: 9.0, placeID: work.id)
        store.save(homeRecord)
        store.save(workRecord)
        store.applyUserFloor(3, recordID: homeRecord.id)
        store.applyUserFloor(3, recordID: workRecord.id)

        let homeExpected = FloorEstimator(samples: store.samples(for: home.id)).expectedDrops()
        let workExpected = FloorEstimator(samples: store.samples(for: work.id)).expectedDrops()
        let outsideExpected = FloorEstimator(samples: store.samples(for: nil)).expectedDrops()
        XCTAssertEqual(try XCTUnwrap(homeExpected[3]), 10.7, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(workExpected[3]), 9.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(outsideExpected[3]), 10.5, accuracy: 0.001)   // 표본 없음 → 기본 3.5m × 3
    }

    func test_removingPlaceDropsOnlyItsSamples() {
        let store = ParkingStore(defaults: isolatedDefaults())
        let home = Place(name: "집", kind: .home, latitude: 37.5, longitude: 127.0, radius: 200)
        let work = Place(name: "회사", kind: .work, latitude: 37.56, longitude: 126.97, radius: 200)
        store.addPlace(home)
        store.addPlace(work)
        let homeRecord = makeRecord(floor: 2, drop: 7.1, placeID: home.id)
        let workRecord = makeRecord(floor: 2, drop: 6.5, placeID: work.id)
        store.save(homeRecord)
        store.save(workRecord)
        store.applyUserFloor(2, recordID: homeRecord.id)
        store.applyUserFloor(2, recordID: workRecord.id)

        store.removePlace(id: work.id)

        XCTAssertEqual(store.places.map(\.id), [home.id])
        XCTAssertEqual(store.calibrationSamples.map(\.placeID), [home.id])
        XCTAssertEqual(store.history.count, 2)   // 주차 기록은 남김
    }
}

/// CLMonitor 대신 add/remove 호출만 기록하는 가짜
@MainActor
private final class FakeGeofenceBackend: GeofenceBackend {
    private(set) var registered: [String: Bool] = [:]   // identifier → insideNow

    func identifiers() async -> [String] { Array(registered.keys) }
    func add(_ place: Place, insideNow: Bool) async { registered[place.id.uuidString] = insideNow }
    func remove(_ identifier: String) async { registered[identifier] = nil }
    func enteredIdentifiers() async -> AsyncStream<String> { AsyncStream { $0.finish() } }
}

@MainActor
final class PlaceGeofenceTests: XCTestCase {
    func test_addAndRemovePlacesKeepsGeofencesInSync() async {
        let backend = FakeGeofenceBackend()
        let store = ParkingStore(defaults: isolatedDefaults())
        let geofence = PlaceGeofence(backend: backend, store: store)
        let home = Place(name: "집", kind: .home, latitude: 37.5, longitude: 127.0, radius: 200)
        let work = Place(name: "회사", kind: .work, latitude: 37.56, longitude: 126.97, radius: 300)

        await geofence.addPlace(home, insideNow: true)
        await geofence.addPlace(work, insideNow: false)
        XCTAssertEqual(backend.registered.count, 2)
        XCTAssertEqual(backend.registered[home.id.uuidString], true)

        await geofence.removePlace(id: work.id)
        XCTAssertEqual(Set(backend.registered.keys), [home.id.uuidString])
        XCTAssertEqual(store.places.map(\.id), [home.id])
    }

    func test_syncRegistersMissingAndDropsStaleGeofences() async {
        // 재설치 · 이관 직후: 저장된 장소는 있는데 원이 없고, 지운 장소의 원이 남아 있는 상황
        let backend = FakeGeofenceBackend()
        let store = ParkingStore(defaults: isolatedDefaults())
        let home = Place(name: "집", kind: .home, latitude: 37.5, longitude: 127.0, radius: 200)
        store.addPlace(home)
        let stale = Place(name: "옛 장소", kind: .other, latitude: 0, longitude: 0, radius: 100)
        await backend.add(stale, insideNow: false)

        await PlaceGeofence(backend: backend, store: store).syncWithStore()

        XCTAssertEqual(Set(backend.registered.keys), [home.id.uuidString])
    }

    func test_nearestPlaceWithinTwiceRadius() {
        let home = Place(name: "집", kind: .home, latitude: 37.5000, longitude: 127.0000, radius: 200)
        let work = Place(name: "회사", kind: .work, latitude: 37.5100, longitude: 127.0000, radius: 200)
        // 집에서 북쪽으로 약 330m (반경×2 = 400m 안), 회사와는 약 780m
        let near = CLLocation(latitude: 37.5030, longitude: 127.0000)
        XCTAssertEqual(PlaceGeofence.nearestPlace(to: near, in: [home, work])?.id, home.id)
        // 둘 다 반경×2 밖
        let far = CLLocation(latitude: 37.5300, longitude: 127.0000)
        XCTAssertNil(PlaceGeofence.nearestPlace(to: far, in: [home, work]))
    }
}

final class ParkingPinLocationTests: XCTestCase {
    private func location(accuracy: Double, latitude: Double) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 127), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: .now)
    }

    func test_keepsLastLocationWithin50m() {
        var keeper = GoodLocationKeeper()
        keeper.consider(location(accuracy: 80, latitude: 37.1))
        keeper.consider(location(accuracy: 30, latitude: 37.2))
        XCTAssertEqual(keeper.best?.coordinate.latitude, 37.2)
        // 그 뒤에 흐려진 위치(지하)가 와도 마지막 좋은 위치를 유지
        keeper.consider(location(accuracy: 120, latitude: 37.3))
        XCTAssertEqual(keeper.best?.coordinate.latitude, 37.2)
    }

    func test_onlyInaccurateLocationsGiveNoPin() {
        var keeper = GoodLocationKeeper()
        keeper.consider(location(accuracy: 80, latitude: 37.1))
        keeper.consider(location(accuracy: -1, latitude: 37.2))   // 음수 = 무효 위치
        XCTAssertNil(keeper.best)
    }
}

final class NotificationTitleTests: XCTestCase {
    func test_titleIncludesPlaceNameWhenKnown() {
        let parked = makeRecord(floor: 3, drop: 10.7)
        XCTAssertEqual(NotificationManager.title(for: parked, placeName: "집"), "집 B3에 주차했어")
        XCTAssertEqual(NotificationManager.title(for: parked, placeName: nil), "B3에 주차했어")
    }
}

final class UncertaintyReasonTests: XCTestCase {
    private let estimator = FloorEstimator()   // 기본 층고 3.5m → B2 예상 7.0m, B3 예상 10.5m

    func test_rampCountMismatchComesFirst() {
        XCTAssertEqual(
            estimator.uncertaintyReason(dropMeters: 10.4, rampCount: 2, imuConfirmedCount: 1, floor: 3),
            "램프는 2개인데 내려간 높이가 10.4m라 B3인지 확실하지 않아"
        )
    }

    func test_heightOffFromExpected() {
        XCTAssertEqual(
            estimator.uncertaintyReason(dropMeters: 11.9, rampCount: 3, imuConfirmedCount: 3, floor: 3),
            "내려간 높이 11.9m가 B3 예상 10.5m와 좀 달라"
        )
    }

    func test_unconfirmedImuRamp() {
        XCTAssertEqual(
            estimator.uncertaintyReason(dropMeters: 10.6, rampCount: 3, imuConfirmedCount: 2, floor: 3),
            "램프 하나는 기울기가 확인되지 않았어"
        )
    }

    func test_noReasonWhenEverythingAgrees() {
        XCTAssertNil(estimator.uncertaintyReason(dropMeters: 10.6, rampCount: 3, imuConfirmedCount: 3, floor: 3))
    }
}
