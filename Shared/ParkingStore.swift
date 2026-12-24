import Foundation
import Combine
import WidgetKit

/// 앱과 위젯이 같은 저장 공간을 쓰기 위한 App Group 이름 (바꾸면 저장 데이터가 사라짐)
enum AppGroup {
    static let id = "group.com.jaewonkim.parkingfloor"
}

/// 주차 기록, 층 보정 표본, 장소 목록을 저장하는 곳
///
/// 사용 시점:
/// - 앱: 주차 저장 / 층 수정 / 장소 추가·편집·삭제
/// - 위젯: 최신 기록 + 장소 이름 읽기 (위젯은 매번 `ParkingStore()`로 새로 읽음)
final class ParkingStore: ObservableObject {
    static let shared: ParkingStore = {
        #if DEBUG
        // UI 스냅샷 테스트로 띄운 경우: 실제 데이터 대신 비어 있는 별도 저장소 (릴리스 빌드엔 없음)
        if let scenario = ProcessInfo.processInfo.environment["PF_SNAPSHOT"] {
            let suite = "snapshot.\(scenario)"
            UserDefaults().removePersistentDomain(forName: suite)
            return ParkingStore(defaults: UserDefaults(suiteName: suite))
        }
        #endif
        return ParkingStore()
    }()

    // @Published: 값이 바뀌면 화면(SwiftUI)이 자동으로 다시 그려짐
    @Published private(set) var latest: ParkingRecord?
    @Published private(set) var history: [ParkingRecord]
    @Published private(set) var calibrationSamples: [CalibrationSample]
    @Published private(set) var places: [Place]

    private let defaults: UserDefaults
    private static let historyLimit = 30
    private static let samplesPerFloorLimit = 10

    enum Key {
        static let latest = "latestRecord"
        static let history = "history"
        static let samples = "calibrationSamples"
        static let places = "places"
        /// 리디자인 전 "집 하나" 시절 키. 이관이 끝나면 지움
        static let legacyHome = "homeLocation"
    }

    init(defaults: UserDefaults? = UserDefaults(suiteName: AppGroup.id)) {
        // App Group을 못 쓰는 환경(서명 안 된 시뮬레이터 등)이면 일반 저장소로 대체
        let defaults = defaults ?? .standard
        self.defaults = defaults
        latest = Self.decode(ParkingRecord.self, defaults, Key.latest)
        history = Self.decode([ParkingRecord].self, defaults, Key.history) ?? []
        calibrationSamples = Self.decode([CalibrationSample].self, defaults, Key.samples) ?? []
        places = Self.decode([Place].self, defaults, Key.places) ?? []
        migrateLegacyHomeIfNeeded()
    }

    // ============================================================
    // 장소
    // ============================================================

    func place(id: UUID?) -> Place? {
        guard let id else { return nil }
        return places.first { $0.id == id }
    }

    func addPlace(_ place: Place) {
        places.append(place)
        persistPlaces()
    }

    func updatePlace(_ place: Place) {
        guard let index = places.firstIndex(where: { $0.id == place.id }) else { return }
        places[index] = place
        persistPlaces()
    }

    /// 장소 삭제. 그 장소의 주차 기록은 남기고(장소 없는 기록이 됨), 층고 학습 표본만 지움
    func removePlace(id: UUID) {
        places.removeAll { $0.id == id }
        persistPlaces()
        save(samples: calibrationSamples.filter { $0.placeID != id })
    }

    // ============================================================
    // 주차 기록
    // ============================================================

    /// 그 장소의 가장 최근 기록 (placeID가 nil이면 장소 밖 기록 중 최신)
    func latest(for placeID: UUID?) -> ParkingRecord? {
        history.first { $0.placeID == placeID }
    }

    /// 새 주차 기록 저장 + 위젯 새로고침
    func save(_ record: ParkingRecord) {
        latest = record
        history.insert(record, at: 0)
        history = Array(history.prefix(Self.historyLimit))
        persistRecords()
    }

    /// 사용자가 층을 확인하거나 고쳤을 때 호출
    /// - 기록의 층을 바꾸고, 그 높이를 그 장소의 보정 표본으로 학습
    /// - 장소별 최신 기록이면 어느 장소든 고칠 수 있음 (홈에서 회사 알약을 골라 고치는 경우)
    @discardableResult
    func applyUserFloor(_ floor: Int, recordID: UUID) -> ParkingRecord? {
        guard let index = history.firstIndex(where: { $0.id == recordID }) else { return nil }
        var record = history[index]
        record.floor = floor
        record.isUserConfirmed = true
        history[index] = record
        if latest?.id == recordID { latest = record }
        persistRecords()
        addCalibrationSample(CalibrationSample(
            recordID: recordID, floor: floor, dropMeters: record.dropMeters, date: .now, placeID: record.placeID
        ))
        return record
    }

    // ============================================================
    // 층 보정 표본
    // ============================================================

    /// 그 장소의 표본만 (FloorEstimator에 넘길 것)
    func samples(for placeID: UUID?) -> [CalibrationSample] {
        guard let placeID else { return [] }   // 장소 밖 기록은 학습 없이 기본 층고
        return calibrationSamples.filter { $0.placeID == placeID }
    }

    private func addCalibrationSample(_ sample: CalibrationSample) {
        // 같은 기록에서 나온 표본은 교체 (두 번 고치면 마지막 값만 남김)
        var samples = calibrationSamples.filter { $0.recordID != sample.recordID }
        if sample.floor > 0 {
            samples.append(sample)
            // 장소 · 층마다 최근 10개만 유지
            let sameSlot = samples.filter { $0.placeID == sample.placeID && $0.floor == sample.floor }
            if sameSlot.count > Self.samplesPerFloorLimit, let oldest = sameSlot.first {
                samples.removeAll { $0.recordID == oldest.recordID }
            }
        }
        save(samples: samples)
    }

    func resetCalibration(placeID: UUID?) {
        save(samples: calibrationSamples.filter { $0.placeID != placeID })
    }

    private func save(samples: [CalibrationSample]) {
        calibrationSamples = samples
        Self.encode(samples, defaults, Key.samples)
    }

    // ============================================================
    // 이관: "집 하나" → 장소 목록 (1회)
    // ============================================================

    /// 리디자인 전 저장 형식(집 위치 하나)
    private struct LegacyHome: Decodable {
        var latitude: Double
        var longitude: Double
        var radius: Double
    }

    /// "homeLocation"이 남아 있으면 "집" 장소로 바꾸고, 기존 기록 · 표본을 전부 그 장소에 연결
    private func migrateLegacyHomeIfNeeded() {
        guard let legacy = Self.decode(LegacyHome.self, defaults, Key.legacyHome) else { return }
        let home = Place(name: "집", kind: .home, latitude: legacy.latitude, longitude: legacy.longitude, radius: legacy.radius)
        places.append(home)
        // 기존 기록은 전부 집에서 생긴 것 (그때는 장소가 집 하나뿐이었음)
        history = history.map { var record = $0; record.placeID = home.id; return record }
        latest = latest.map { var record = $0; record.placeID = home.id; return record }
        calibrationSamples = calibrationSamples.map { var sample = $0; sample.placeID = home.id; return sample }

        persistPlaces()
        Self.encode(latest, defaults, Key.latest)
        Self.encode(history, defaults, Key.history)
        Self.encode(calibrationSamples, defaults, Key.samples)
        defaults.removeObject(forKey: Key.legacyHome)
    }

    // ============================================================
    // 내부 도우미
    // ============================================================

    private func persistPlaces() {
        Self.encode(places, defaults, Key.places)
        // 위젯이 장소 이름("집")을 보여주므로 같이 갱신
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func persistRecords() {
        Self.encode(latest, defaults, Key.latest)
        Self.encode(history, defaults, Key.history)
        // 잠금화면 위젯이 새 층을 바로 보여주도록 갱신 요청
        WidgetCenter.shared.reloadAllTimelines()
    }

    // JSON으로 바꿔서 저장 / 꺼내서 다시 구조체로 복원
    // <T: Codable>: 어떤 Codable 타입이든 받을 수 있는 제네릭 함수
    private static func encode<T: Encodable>(_ value: T, _ defaults: UserDefaults, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ defaults: UserDefaults, _ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
