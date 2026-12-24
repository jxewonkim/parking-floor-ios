import Foundation
import CoreLocation

// ============================================================
// 앱과 위젯이 같이 쓰는 데이터 모양 정의
// ============================================================

/// 지상 기준 높이를 어디서 잡았는지 (나중에 기록 파일을 보며 튜닝할 때 참고)
enum ReferenceSource: String, Codable {
    case ramps          // 기압계로 찾은 첫 번째 주차장 램프 직전 높이
    case sessionStart   // 램프가 없으면 추적을 시작한 순간의 높이

    var label: String {
        switch self {
        case .ramps: "램프 기준"
        case .sessionStart: "시작점 기준"
        }
    }
}

/// 주차 기록 한 건
struct ParkingRecord: Codable, Equatable, Identifiable {
    // 판정이 얼마나 믿을 만한지
    // high: 기압 램프 수 = 판정 층, 예상 높이와 가깝고, 모든 램프를 IMU 기울기로도 확인
    // low: 하나라도 어긋남 → 사용자 확인 권장
    enum Confidence: String, Codable { case high, low }

    var id = UUID()
    var floor: Int                // 0 = 지상, 1 = B1, 2 = B2 ...
    var parkedAt: Date
    var dropMeters: Double        // 지상 기준 내려간 높이 (m)
    var rampCount: Int            // 기압계로 센 주차장 램프 수
    // IMU 기울기로도 확인된 램프 수. 옵셔널(?)인 이유: 이 값이 생기기 전에 저장된 기록도 읽을 수 있게
    var imuConfirmedCount: Int?
    var confidence: Confidence
    var reference: ReferenceSource
    var isUserConfirmed = false   // 사용자가 "맞아" 또는 직접 수정했는지
    // 아래 셋은 리디자인 때 추가. 옵셔널이라 옛 기록도 그대로 읽힘
    var placeID: UUID?            // 어느 장소에서 주차했는지 (장소 밖 수동 기록이면 nil)
    var latitude: Double?         // 지하로 들어가기 직전 GPS 좌표 (정확도 50m 이내 마지막 값)
    var longitude: Double?

    var floorLabel: String { FloorLabel.text(for: floor) }

    /// 알림 본문: "램프 3개 (IMU 확인 3) · 10.7m 내려감"
    var detailText: String {
        // map: 값이 있으면 괄호 문구로 바꾸고, 옛 기록(nil)이면 빈 문자열
        let imu = imuConfirmedCount.map { " (IMU 확인 \($0))" } ?? ""
        return "램프 \(rampCount)개\(imu) · \(String(format: "%.1f", dropMeters))m 내려감"
    }

    /// 홈 큰 층 카드 꼬리표: "01.15 09:30 · 램프 3개 · 10.7m 내려감"
    var metaText: String {
        "\(Self.stampFormatter.string(from: parkedAt)) · 램프 \(rampCount)개 · \(String(format: "%.1f", dropMeters))m 내려감"
    }

    /// 주차 핀 좌표 (GPS가 없던 옛 기록이면 nil → 지도는 장소 좌표에 찍음)
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "MM.dd HH:mm"
        return formatter
    }()

    /// 위젯 미리보기에 쓰는 가짜 데이터
    static let preview = ParkingRecord(
        floor: 3, parkedAt: .now.addingTimeInterval(-3600), dropMeters: 10.4,
        rampCount: 3, imuConfirmedCount: 3, confidence: .high, reference: .ramps
    )
}

enum FloorLabel {
    /// 숫자 층을 화면용 글자로 바꿈 (0 → "지상", 3 → "B3")
    static func text(for floor: Int) -> String { floor <= 0 ? "지상" : "B\(floor)" }
}

/// 사용자가 확인해 준 "이 높이만큼 내려가면 이 층" 표본 (층별 높이 학습용)
struct CalibrationSample: Codable, Equatable {
    var recordID: UUID        // 같은 기록을 두 번 고쳐도 표본이 중복되지 않게
    var floor: Int
    var dropMeters: Double
    var date: Date
    var placeID: UUID?        // 건물마다 층고가 달라서 장소별로 따로 학습
}

/// 자주 가는 장소 (집 · 회사 · 직접 입력). 장소마다 지오펜스 · 층고 학습 · 지하 층수가 따로
struct Place: Codable, Identifiable, Equatable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case home, work, other

        /// 장소 추가 3단계에서 고르는 기본 이름
        var defaultName: String {
            switch self {
            case .home: "집"
            case .work: "회사"
            case .other: ""
            }
        }
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var latitude: Double
    var longitude: Double
    var radius: Double        // 미터. 이 원 안에 들어오면 추적 시작
    var basementCount = 4     // 지하 몇 층까지 있는지 (층 동그라미 · 고르기 목록 개수)

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// 지도 장소 핀에 쓰는 첫 글자 (집 → "집", 회사 → "회")
    var initial: String { String(name.prefix(1)) }
}
