import SwiftUI
import CoreLocation
import CoreMotion
import UserNotifications

/// 설정 화면: 장소 목록, 권한, 장소별 층 높이 학습 상태, 단축어 백업 안내, 기록 파일, 최근 주차
/// 모양은 시스템 Form(설정 앱 같은 목록) 그대로 두고, 글꼴 · 색 · 바탕만 앱과 맞춤
struct SettingsView: View {
    @ObservedObject private var store = ParkingStore.shared
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var router = AppRouter.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    // @State: 이 화면 안에서만 쓰는 값 (바뀌면 화면 갱신)
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var motionStatus = CMAltimeter.authorizationStatus()
    @State private var traces: [URL] = []
    /// 지금 띄운 장소 화면 (추가 또는 편집). nil이면 아무것도 안 띄움
    @State private var placeSheet: PlaceSheet?

    /// 장소 화면을 어떤 용도로 띄웠는지
    /// Identifiable: 화면을 띄우고 닫을 때 기준이 되는 이름표(id)가 있다는 뜻
    private enum PlaceSheet: Identifiable {
        case add
        case edit(Place)

        var id: String {
            switch self {
            case .add: "add"
            case .edit(let place): place.id.uuidString
            }
        }
    }

    var body: some View {
        Form {
            placesSection
            permissionSection
            // 장소마다 층 높이 학습 묶음을 하나씩 (마지막 묶음에만 설명 글)
            ForEach(store.places) { place in
                PlaceCalibrationSection(place: place, showsFooter: place.id == store.places.last?.id)
            }
            shortcutSection
            traceSection
            historySection
        }
        // 버튼 · 스위치 같은 강조색을 앱 파랑으로
        .tint(Palette.blue)
        // 시스템 회색 바탕 대신 앱 바탕색 (흰 줄들은 그대로)
        .scrollContentBackground(.hidden)
        .background(Palette.bg.ignoresSafeArea())
        .navigationTitle("설정")
        // 장소 추가 · 편집은 화면 전체를 덮는 3단계 흐름으로 띄움 (끝나면 스스로 닫힘)
        .fullScreenCover(item: $placeSheet) { sheet in
            switch sheet {
            case .add: AddPlaceFlow()
            case .edit(let place): AddPlaceFlow(editing: place)
            }
        }
        // 장소 저장 뒤 "집 저장했어" 토스트가 이 화면에서도 보이게
        .routerToast(router)
        // .task: 화면이 처음 나타날 때 비동기 작업 실행
        .task { await refreshStatuses() }
        // 설정 앱에서 권한을 바꾸고 돌아왔을 때 상태 다시 읽기
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshStatuses() } }
        }
    }

    // ============================================================
    // 장소
    // ============================================================

    private var placesSection: some View {
        Section {
            ForEach(store.places) { place in
                Button {
                    placeSheet = .edit(place)
                } label: {
                    placeRow(place)
                }
            }
            // 줄을 왼쪽으로 밀면 나오는 「삭제」
            .onDelete(perform: deletePlaces)

            Button {
                placeSheet = .add
            } label: {
                Label("장소 추가", systemImage: "plus")
                    .font(Typo.font(15, .semibold))
            }
        } header: {
            Text("장소").formHeader()
        } footer: {
            Text("장소 원 안에 들어오면 앱이 꺼져 있어도 자동으로 기록을 시작해.").formFooter()
        }
    }

    /// 장소 한 줄: 굵은 이름 + 「반경 200m · 지하 4층」, 오른쪽 꺾쇠(눌러서 편집)
    private func placeRow(_ place: Place) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(place.name)
                    .font(Typo.font(15, .bold))
                    .foregroundStyle(Palette.ink)
                Text("반경 \(Int(place.radius))m · 지하 \(place.basementCount)층")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.ink2)
                    .monospacedDigit()
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.ink3)
        }
        .padding(.vertical, 2)
    }

    /// 장소 삭제. 저장 목록과 iOS에 등록한 원(지오펜스)을 같이 지워야 하므로 PlaceGeofence를 거침
    /// offsets: 목록에서 지운 줄 번호들
    private func deletePlaces(at offsets: IndexSet) {
        let ids = offsets.map { store.places[$0].id }
        // Task: 기다려야 하는 작업(await)을 화면을 멈추지 않고 뒤에서 실행
        Task {
            for id in ids {
                await PlaceGeofence.shared.removePlace(id: id)
            }
        }
    }

    // ============================================================
    // 권한
    // ============================================================

    private var permissionSection: some View {
        Section {
            permissionRow("위치", status: locationStatusText, isOK: location.hasAlwaysAuthorization) {
                switch location.authorization {
                case .notDetermined, .authorizedWhenInUse: location.requestAuthorization()
                default: openSettings()
                }
            }
            permissionRow("동작 및 피트니스", status: motionStatusText, isOK: motionStatus == .authorized) {
                if motionStatus == .notDetermined {
                    MotionPermission.request { motionStatus = CMAltimeter.authorizationStatus() }
                } else {
                    openSettings()
                }
            }
            permissionRow("알림", status: notificationStatusText, isOK: notificationStatus == .authorized) {
                if notificationStatus == .notDetermined {
                    Task {
                        _ = await NotificationManager.shared.requestAuthorization()
                        await refreshStatuses()
                    }
                } else {
                    openSettings()
                }
            }
        } header: {
            Text("권한").formHeader()
        } footer: {
            Text("위치는 ‘항상 허용’이어야 앱이 꺼져 있을 때도 장소 도착을 감지할 수 있어. ‘정확한 위치’도 켜 둬.").formFooter()
        }
    }

    private func permissionRow(_ title: String, status: String, isOK: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: isOK ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(isOK ? Palette.green : Palette.orange)
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text(status)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.ink2)
            }
        }
        // 이미 허용됐으면 누를 필요가 없으니 꺼 둠
        .disabled(isOK)
    }

    private var locationStatusText: String {
        switch location.authorization {
        case .authorizedAlways: "항상 허용"
        case .authorizedWhenInUse: "사용 중에만 · 눌러서 ‘항상’으로"
        case .denied, .restricted: "거부됨 · 설정 열기"
        default: "눌러서 허용"
        }
    }

    private var motionStatusText: String {
        switch motionStatus {
        case .authorized: "허용"
        case .denied, .restricted: "거부됨 · 설정 열기"
        default: "눌러서 허용"
        }
    }

    private var notificationStatusText: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: "허용"
        case .denied: "거부됨 · 설정 열기"
        default: "눌러서 허용"
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    private func refreshStatuses() async {
        notificationStatus = await NotificationManager.shared.authorizationStatus()
        motionStatus = CMAltimeter.authorizationStatus()
        traces = TraceRecorder.savedTraces()
    }

    // ============================================================
    // 단축어 백업 안내
    // ============================================================

    private var shortcutSection: some View {
        Section {
            shortcutStep(
                title: "① 장소 도착하면 추적 시작",
                detail: "단축어 앱 › 자동화 › + › 도착 › 장소 선택 › 즉시 실행 (장소마다 하나씩)\n동작: 어딨니내차 ‘주차 추적 시작’"
            )
            shortcutStep(
                title: "② CarPlay 해제되면 주차 저장",
                detail: "자동화 › + › CarPlay › 연결 해제 시 › 즉시 실행\n동작: 어딨니내차 ‘주차 층 저장’"
            )
        } header: {
            Text("단축어 백업 (선택)").formHeader()
        } footer: {
            Text("앱이 혼자서도 감지하지만, 이걸 걸어 두면 iOS가 앱을 재워서 놓치는 경우까지 막을 수 있어.").formFooter()
        }
    }

    /// 단축어 설정 한 단계: 굵은 제목 + 회색 경로 설명
    private func shortcutStep(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Typo.font(15, .bold))
                .foregroundStyle(Palette.ink)
            Text(detail)
                .font(Typo.caption)
                .foregroundStyle(Palette.ink2)
        }
        .padding(.vertical, 2)
    }

    // ============================================================
    // 기록 파일 / 최근 주차
    // ============================================================

    private var traceSection: some View {
        Section {
            if traces.isEmpty {
                Text("아직 없음")
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink3)
            } else {
                ForEach(traces, id: \.self) { url in
                    // ShareLink: 공유 시트(AirDrop, 파일 저장 등)를 여는 버튼
                    ShareLink(item: url) {
                        Label(url.deletingPathExtension().lastPathComponent, systemImage: "doc.text")
                            .font(Typo.body)
                    }
                }
            }
        } header: {
            Text("센서 기록 파일").formHeader()
        } footer: {
            Text("판정이 틀렸을 때 이 파일을 보면 기울기·높이 변화를 확인하고 기준값을 조정할 수 있어.").formFooter()
        }
    }

    private var historySection: some View {
        Section {
            if store.history.isEmpty {
                Text("아직 없음")
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink3)
            }
            ForEach(store.history) { record in
                historyRow(record)
            }
        } header: {
            Text("최근 주차").formHeader()
        }
    }

    /// 최근 주차 한 줄: 층 | 장소 이름 + 시각 | 내려간 높이 · 램프 수 | 확인 표시
    private func historyRow(_ record: ParkingRecord) -> some View {
        HStack(spacing: 10) {
            Text(record.floorLabel)
                .font(Typo.cardTitle)
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                // 장소 밖에서 직접 기록했거나 장소를 지웠으면 「–」
                Text(store.place(id: record.placeID)?.name ?? "–")
                    .font(Typo.font(15, .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                // 「01.15 09:30」
                Text(ParkingRecord.stampFormatter.string(from: record.parkedAt))
                    .font(Typo.tag)
                    .foregroundStyle(Palette.ink3)
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            // 「10.7m · 램프 3/3」 (3/3 = 기압계로 센 램프 / 기울기로도 확인된 램프)
            Text("\(record.dropMeters, specifier: "%.1f")m · 램프 \(record.rampCount)\(record.imuConfirmedCount.map { "/\($0)" } ?? "")")
                .font(Typo.tag)
                .foregroundStyle(Palette.ink2)
                .monospacedDigit()
            if record.isUserConfirmed {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(Palette.green)
            }
        }
    }
}

// ============================================================
// 층 높이 학습 (장소 하나당 한 묶음)
// ============================================================

/// 장소 하나의 층 높이 학습 상태: B1 ~ B(지하 층수)마다 예상 높이와 몇 번 배웠는지
/// 묶음마다 「학습 초기화」 확인 창을 따로 띄워야 해서 작은 화면 조각(View)으로 분리
private struct PlaceCalibrationSection: View {
    let place: Place
    /// 마지막 장소 묶음에만 설명 글을 붙임 (장소마다 같은 글이 반복되지 않게)
    let showsFooter: Bool

    @ObservedObject private var store = ParkingStore.shared
    @State private var showResetConfirm = false

    var body: some View {
        // 이 장소에서 사용자가 확인해 준 표본만으로 층마다 예상 높이 계산 (건물마다 층고가 달라서)
        let samples = store.samples(for: place.id)
        let expected = FloorEstimator(basementCount: place.basementCount, samples: samples).expectedDrops()

        Section {
            // 1...n: 1부터 n까지. id: \.self → 숫자 자체를 각 줄의 이름표로 씀
            ForEach(1...place.basementCount, id: \.self) { floor in
                let count = samples.filter { $0.floor == floor }.count
                LabeledContent {
                    // 「약 7.0m · 2회 학습」, 아직 배운 적 없으면 「약 7.0m · 추정값」
                    Text("약 \(expected[floor] ?? 0, specifier: "%.1f")m · \(count == 0 ? "추정값" : "\(count)회 학습")")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.ink2)
                        .monospacedDigit()
                } label: {
                    Text(FloorLabel.text(for: floor))
                        .font(Typo.font(15, .semibold))
                        .foregroundStyle(Palette.ink)
                }
            }
            Button("학습 초기화", role: .destructive) { showResetConfirm = true }
                .font(Typo.body)
                .confirmationDialog("\(place.name) 층 높이 학습 기록을 모두 지울까?", isPresented: $showResetConfirm, titleVisibility: .visible) {
                    Button("지우기", role: .destructive) { store.resetCalibration(placeID: place.id) }
                }
        } header: {
            Text("층 높이 학습 · \(place.name)").formHeader()
        } footer: {
            if showsFooter {
                Text("주차 후 알림이나 홈에서 층을 확인해 주면, 장소마다 층별로 실제로 몇 m 내려가는지 배워서 점점 정확해져. 처음엔 한 층을 3.5m로 가정해.").formFooter()
            }
        }
    }
}

/// 구역 머리말 · 꼬리말 글꼴 (Pretendard). 색은 시스템 기본(회색) 그대로
private extension Text {
    func formHeader() -> Text { font(Typo.font(13, .semibold, relativeTo: .footnote)) }
    func formFooter() -> Text { font(Typo.caption) }
}

/// 동작 및 피트니스 권한 팝업 띄우기
/// 이 권한은 직접 요청하는 함수가 없어서, 기압계를 잠깐 켜면 iOS가 대신 물어봄
@MainActor
enum MotionPermission {
    private static let altimeter = CMAltimeter()

    static func request(completion: @escaping () -> Void) {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { completion(); return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { _, _ in
            MainActor.assumeIsolated {
                altimeter.stopRelativeAltitudeUpdates()
                completion()
            }
        }
    }
}
