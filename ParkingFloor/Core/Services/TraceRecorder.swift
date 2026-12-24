import Foundation

/// 추적 한 번의 센서 기록을 CSV 파일로 남김
///
/// 왜 필요?: 실제 주차장에서 판정이 틀렸을 때, 기울기/높이 그래프를 보고
/// 임계값(4°, 1.2m 등)을 우리 주차장에 맞게 조정하려고.
/// 설정 화면 > 기록 파일에서 공유(AirDrop 등) 가능.
struct TraceRecorder {
    private var rows: [String] = []
    private var lastRowTime: TimeInterval = 0
    private static let keepCount = 20

    mutating func reset() {
        rows = []
        lastRowTime = 0
    }

    /// 0.5초에 한 줄만 기록 (10Hz 그대로 쓰면 파일이 너무 커짐)
    /// 중력 벡터(gx, gy, gz)와 회전 속도를 그대로 남겨서, 나중에 IMU 확인 기준을 다시 계산해볼 수 있게 함
    mutating func record(
        time: TimeInterval, altitude: Double, rampCount: Int, imuConfirmed: Int,
        gravity: SIMD3<Double>, rotationRate: Double, carPlay: Bool, gpsAccuracy: Double?
    ) {
        guard time - lastRowTime >= 0.5 else { return }
        lastRowTime = time
        let accuracy = gpsAccuracy.map { String(format: "%.0f", $0) } ?? ""
        rows.append(String(
            format: "%.1f,%.2f,%d,%d,%.4f,%.4f,%.4f,%.3f,%d,",
            time, altitude, rampCount, imuConfirmed, gravity.x, gravity.y, gravity.z, rotationRate, carPlay ? 1 : 0
        ) + accuracy)
    }

    /// 파일로 저장. 첫 줄엔 판정 요약을 주석(#)으로 넣음
    @discardableResult
    func save(summary: String) -> URL? {
        guard !rows.isEmpty, let folder = Self.folder else { return nil }
        let name = Self.fileDateFormatter.string(from: .now) + ".csv"
        let url = folder.appendingPathComponent(name)
        let header = "time,altitude_m,ramps,imu_ok,gx,gy,gz,rot_rad_s,carplay,gps_acc_m"
        let text = (["# \(summary)", header] + rows).joined(separator: "\n")
        try? text.write(to: url, atomically: true, encoding: .utf8)
        Self.pruneOldFiles()
        return url
    }

    /// 저장된 기록 파일 목록 (최신순)
    static func savedTraces() -> [URL] {
        guard let folder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // 파일 이름이 날짜라서 이름 역순 정렬 = 최신순
        return files.filter { $0.pathExtension == "csv" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func pruneOldFiles() {
        // dropFirst(20): 최신 20개를 건너뛴 나머지(오래된 것)를 삭제
        for url in savedTraces().dropFirst(keepCount) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static var folder: URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let folder = documents.appendingPathComponent("Traces", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()
}
