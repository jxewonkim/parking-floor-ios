import SwiftUI
import NMapsMap

/// 홈 화면
///
/// 위에서 아래로: 장소 알약 + 톱니 → 큰 층 카드 → 지도 띠 → 층 동그라미 → 추적 줄
/// 장소가 하나도 없으면 큰 카드 자리에 「장소 추가」 안내(빈 상태)가 오고, 그 아래엔 추적 줄만 남음
struct HomeView: View {
    // @ObservedObject: 이 객체의 @Published 값이 바뀌면 화면을 다시 그림
    @ObservedObject private var store = ParkingStore.shared
    @ObservedObject private var tracker = ParkingTracker.shared
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var router = AppRouter.shared
    // scenePhase: 앱이 지금 화면 앞에 보이는지(active) 뒤로 갔는지 알려주는 시스템 값
    @Environment(\.scenePhase) private var scenePhase

    // @State: 이 화면 안에서만 쓰는 값. 바뀌면 화면을 다시 그림
    /// 사용자가 알약으로 직접 고른 장소. nil이면 아래 selectedPlace의 기본 선택 규칙을 따름
    @State private var pickedPlaceID: UUID?
    /// 홈 위에 화면 전체를 덮어 띄운 화면 (지도 · 장소 추가 · 층 확인). nil이면 아무것도 안 띄움
    @State private var cover: HomeCover?
    /// 설정 화면으로 넘어갔는지 (톱니 버튼과 주황 안내 줄이 같이 씀)
    @State private var showSettings = false

    /// 지금 보여줄 장소. 위에서부터 먼저 맞는 것을 고름
    /// 1. 알약으로 직접 고른 장소 (그사이 지워졌으면 건너뜀)
    /// 2. 추적 중이면 추적 중인 장소
    /// 3. 가장 최근 주차 기록의 장소
    /// 4. 첫 번째 장소 (장소가 없으면 nil → 빈 상태 화면)
    private var selectedPlace: Place? {
        if let place = store.place(id: pickedPlaceID) { return place }
        if tracker.isTracking, let place = store.place(id: tracker.activePlace?.id) { return place }
        if let place = store.place(id: store.latest?.placeID) { return place }
        return store.places.first
    }

    var body: some View {
        NavigationStack {
            content
                .screenBackground()
                // 시스템 제목 줄은 숨기고 직접 만든 윗줄(알약 + 톱니)을 씀
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $showSettings) { SettingsView() }
                .routerToast(router)
                // item 방식: cover에 값이 들어가면 그 화면을 띄우고, 닫히면 자동으로 nil이 됨
                .fullScreenCover(item: $cover) { item in
                    switch item {
                    case .mapScreen(let placeID): MapScreen(initialPlaceID: placeID)
                    case .addPlace(let kind): AddPlaceFlow(initialKind: kind)
                    case .confirm(let recordID): ConfirmFloorScreen(recordID: recordID)
                    }
                }
                // 앱을 다시 볼 때마다 CarPlay 연결 상태 갱신
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { tracker.refreshCarPlayStatus() }
                }
                // 추적 쪽 안내 문구("추적을 취소했어" 등)는 화면 아래 토스트로 보여줌
                .onChange(of: tracker.lastMessage) { _, message in
                    if let message { router.showToast(message) }
                }
                // 알림을 탭해서 열린 경우 층 확인 화면을 띄우고, 요청은 지움
                // initial: true → 화면이 처음 뜰 때 이미 값이 들어와 있어도 바로 처리
                .onChange(of: router.pendingConfirmRecordID, initial: true) { _, recordID in
                    guard let recordID else { return }
                    cover = .confirm(recordID)
                    router.pendingConfirmRecordID = nil
                }
                // 추적이 새로 시작되거나 새 주차 기록이 생기면 직접 고른 장소를 풀어서
                // 기본 선택(추적 중인 장소 · 방금 주차한 장소)이 보이게 함
                .onChange(of: tracker.isTracking) { _, tracking in
                    if tracking { pickedPlaceID = nil }
                }
                .onChange(of: store.latest?.id) { _, _ in
                    pickedPlaceID = nil
                }
        }
    }

    // ============================================================
    // 화면 뼈대
    // ============================================================

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(spacing: 14) {
                    // if let: 장소가 있으면 그 장소 카드들, 없으면 빈 상태 카드
                    if let place = selectedPlace {
                        let record = store.latest(for: place.id)
                        heroCard(place: place, record: record)
                        mapStrip(place: place, record: record)
                        if let record {
                            floorsCard(place: place, record: record)
                        }
                    } else {
                        emptyCard
                    }
                    trackingCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }

    // ============================================================
    // 윗줄: 장소 알약 + 톱니
    // ============================================================

    /// 알약 그림자가 가로 스크롤 영역에 잘리지 않게 위아래로 남겨 두는 여유
    private static let pillShadowRoom: CGFloat = 16

    private var topBar: some View {
        HStack(spacing: 10) {
            // 장소가 많으면(4개 초과) 옆으로 밀어서 봄. 적으면 움직이지 않음(basedOnSize)
            ScrollView(.horizontal, showsIndicators: false) {
                placePills
                    .padding(.leading, 20)
                    .padding(.vertical, Self.pillShadowRoom)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // 그림자 여유만큼 늘어난 높이를 바깥 배치에선 다시 빼서, 윗줄 간격은 시안 그대로
            .padding(.vertical, -Self.pillShadowRoom)

            CircleIconButton(systemName: "gearshape", label: "설정") { showSettings = true }
                .padding(.trailing, 20)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var placePills: some View {
        if let place = selectedPlace {
            // Binding(get:set:): 알약이 "지금 선택"을 읽고(get), 눌리면 고른 장소를 기억(set)
            PillGroup(
                items: store.places,
                selection: Binding(get: { place }, set: { pickedPlaceID = $0.id }),
                label: { $0.name },
                onAdd: { cover = .addPlace(nil) }
            )
        } else {
            addPlacePill
        }
    }

    /// 장소가 없을 때 알약 자리: 「+ 장소 추가」 하나 (흰 알약 묶음과 같은 모양)
    private var addPlacePill: some View {
        Button { cover = .addPlace(nil) } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 15, weight: .bold))
                Text("장소 추가").font(Typo.font(14, .semibold))
            }
            .foregroundStyle(Palette.blue)
            .padding(.horizontal, 12)
            .frame(height: 36)
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(Palette.card, in: Capsule())
        .cardShadow()
    }

    // ============================================================
    // 큰 층 카드
    // ============================================================

    private func heroCard(place: Place, record: ParkingRecord?) -> some View {
        HomeHeroCard(title: "마지막 주차 · \(place.name)") {
            if let record {
                HomeBigNumber(text: record.floorLabel, color: Palette.blue)
                // Text 안에 Text를 넣으면 "2시간 17분 전"처럼 시간이 흐르며 자동 갱신
                Text("\(Text(record.parkedAt, style: .relative)) 전")
                    .font(Typo.cardTitle)
                Text(record.metaText)
                    .font(Typo.tag)
                    .foregroundStyle(Palette.ink3)
                    .monospacedDigit()
                    .padding(.top, 3)
                chip(for: record)
                    .padding(.top, 12)
            } else {
                HomeBigNumber(text: "–", color: Palette.blueMid)
                Text("아직 주차 기록이 없어")
                    .font(Typo.cardTitle)
                Text("\(place.name) 근처에 오면 자동으로 시작돼")
                    .font(Typo.tag)
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 3)
            }
        }
    }

    /// 상태 칩 하나. 「확인 필요」만 버튼이라 누르면 층 확인 화면
    @ViewBuilder
    private func chip(for record: ParkingRecord) -> some View {
        let kind = StatusChip.Kind.of(record)
        if kind == .needsCheck {
            Button { cover = .confirm(record.id) } label: { StatusChip(kind: kind) }
                .buttonStyle(.plain)
        } else {
            StatusChip(kind: kind)
        }
    }

    /// 빈 상태(장소 0개) 카드: 집 · 회사 추가 버튼 (누르면 장소 추가 흐름에 종류를 미리 채워서)
    private var emptyCard: some View {
        HomeHeroCard(title: "마지막 주차") {
            HomeBigNumber(text: "–", color: Palette.blueMid)
            Text("아직 장소가 없어")
                .font(Typo.cardTitle)
            Text("집이나 회사를 추가하면\n근처에 올 때 자동으로 기록해")
                .font(Typo.tag)
                .foregroundStyle(Palette.ink3)
                .lineSpacing(4)
                .padding(.top, 3)
            // 카드 안 두 버튼은 시안대로 높이 48 · 글자 14
            HStack(spacing: 8) {
                Button { cover = .addPlace(.home) } label: {
                    Text("집 추가하기").font(Typo.font(14, .bold))
                }
                .buttonStyle(PrimaryButtonStyle(height: 48))
                Button { cover = .addPlace(.work) } label: {
                    Text("회사 추가하기").font(Typo.font(14, .bold))
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.top, 16)
        }
    }

    // ============================================================
    // 지도 띠
    // ============================================================

    /// 손으로 못 움직이는 작은 지도. 카드 전체가 버튼이라 누르면 지도 화면
    private func mapStrip(place: Place, record: ParkingRecord?) -> some View {
        // 장소 핀 + (기록이 있으면) 주차 핀
        var pins: [MapPin] = [.place(place)]
        if let record { pins.append(.parking(record, place)) }
        // 시안에서 지도(모서리 18)를 카드(22)가 한 번 더 잘라 카드 모서리로 보이므로 22로 자름
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button { cover = .mapScreen(place.id) } label: {
            // 아래 유리 줄이 왼쪽 아래 네이버 로고를 덮으니 로고를 오른쪽 위로
            // 장소 핀 + 주차 핀이 둘 다 보이게: 위는 핀 그림 높이만큼, 아래는 유리 줄만큼 띄움
            NaverMapView(pins: pins, interactive: false, camera: .fitPlace(place.id),
                         logoAlign: .rightTop, logoMargin: UIEdgeInsets(top: 8, left: 0, bottom: 0, right: 8),
                         fitPadding: UIEdgeInsets(top: 52, left: 48, bottom: 62, right: 48))
                // 지도는 터치를 받지 않게 → 누르면 바깥 버튼이 받음
                .allowsHitTesting(false)
                .frame(height: 128)
                .overlay(alignment: .bottom) { mapFooter(place: place) }
                .clipShape(shape)
                .contentShape(shape)
                .card(padding: EdgeInsets())
        }
        .buttonStyle(.plain)
    }

    /// 지도 아래 유리 줄: 왼쪽 장소 이름 · 「지하주차장 입구 기준」, 오른쪽 「지도 보기 ›」
    private func mapFooter(place: Place) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(place.name)
                    .font(Typo.font(13, .semibold))
                    .foregroundStyle(Palette.ink)
                Text("지하주차장 입구 기준")
                    .font(Typo.font(12, .medium))
                    .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            Text("지도 보기 ›")
                .font(Typo.font(13, .semibold))
                .foregroundStyle(Palette.blue)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        // 흰색 92% + 뒤 비침 흐림(material) 두 겹 = 유리 느낌
        .background(Color.white.opacity(0.92), in: shape)
        .background(.ultraThinMaterial, in: shape)
        .padding(12)
    }

    // ============================================================
    // 층 동그라미
    // ============================================================

    /// 실제 층을 눌러 고치는 카드. 누르면 저장 + 그 높이를 이 장소 층고로 학습
    private func floorsCard(place: Place, record: ParkingRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("실제 층을 눌러줘")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.ink2)
                Spacer()
                Text("층 높이 학습")
                    .font(Typo.font(12, .medium))
                    .foregroundStyle(Palette.ink3)
            }
            HStack(spacing: 0) {
                // ForEach(1...n): B1부터 장소의 지하 층수까지 동그라미를 반복해서 만듦
                ForEach(1...max(1, place.basementCount), id: \.self) { floor in
                    // 동그라미 사이 간격: 최소 10, 남는 폭은 고르게 (양 끝 동그라미는 카드 끝에 붙음)
                    if floor > 1 { Spacer(minLength: 10) }
                    HomeFloorCircle(floor: floor, isSelected: floor == record.floor) {
                        saveFloor(floor, record: record)
                    }
                    // 동그라미가 간격보다 먼저 폭을 받게 (최대 70까지 커짐)
                    .layoutPriority(1)
                }
            }
        }
        .card()
    }

    private func saveFloor(_ floor: Int, record: ParkingRecord) {
        store.applyUserFloor(floor, recordID: record.id)
        router.showToast("\(FloorLabel.text(for: floor)) 저장 · 층 높이 배웠어")
    }

    // ============================================================
    // 추적 줄
    // ============================================================

    private var trackingCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HomeStatusDot(isOn: tracker.isTracking)
                trackingTitle
                    // 폭이 모자라면 오른쪽 설명이 먼저 줄어들게
                    .layoutPriority(1)
                Text(trackingDetail)
                    .font(Typo.tag)
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                if !tracker.isTracking {
                    Button("직접 시작") { tracker.start(reason: .manual, place: selectedPlace) }
                        .buttonStyle(.plain)
                        .font(Typo.font(14, .bold))
                        .foregroundStyle(Palette.blue)
                        .padding(.leading, 6)
                }
            }
            .font(Typo.font(14, .medium))

            // 장소는 있는데 위치 권한이 「항상」이 아니면 자동 기록이 안 되므로 한 줄 안내
            if !store.places.isEmpty && !location.hasAlwaysAuthorization {
                Button { showSettings = true } label: {
                    Text("위치 ‘항상 허용’이 필요해 · 설정")
                        .font(Typo.font(12.5, .semibold, relativeTo: .footnote))
                        .foregroundStyle(Palette.orange)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }

            if tracker.isTracking {
                HStack(spacing: 8) {
                    // %+.1fm: 부호를 꼭 붙이고 소수 첫째 자리까지 (예: -7.1m)
                    HomeMetricBox(title: "높이 변화", value: String(format: "%+.1fm", tracker.liveAltitude))
                    HomeMetricBox(title: "램프 (기압)", value: "\(tracker.rampCount)개")
                    HomeMetricBox(title: "IMU 확인", value: "\(tracker.imuConfirmedCount)개")
                }
                .padding(.top, 14)

                // 카드 안 두 버튼은 시안대로 높이 48 · 글자 14
                HStack(spacing: 8) {
                    Button { tracker.finish(trigger: .manual) } label: {
                        Text("지금 저장").font(Typo.font(14, .bold))
                    }
                    .buttonStyle(PrimaryButtonStyle(height: 48))
                    Button { tracker.cancel() } label: {
                        Text("취소").font(Typo.font(14, .bold))
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .padding(.top, 16)
            }
        }
        .card()
    }

    /// 「대기 중」 또는 「추적 중 · 03:12」 (경과 시간이 1초마다 올라감)
    @ViewBuilder
    private var trackingTitle: some View {
        if tracker.isTracking, let startedAt = tracker.startedAt {
            Text("추적 중 · \(Text(startedAt, style: .timer))")
                .monospacedDigit()
        } else {
            Text(tracker.isTracking ? "추적 중" : "대기 중")
        }
    }

    /// 추적 줄 오른쪽 작은 글자: 「CarPlay 없음」, 추적 중이면 「집 근처 도착 · CarPlay 연결됨」
    private var trackingDetail: String {
        let carPlay = tracker.carPlayConnected ? "CarPlay 연결됨" : "CarPlay 없음"
        guard tracker.isTracking, let reason = tracker.startReason else { return carPlay }
        return "\(reason.rawValue) · \(carPlay)"
    }
}

// ============================================================
// 홈에서 띄우는 전체 화면 종류
// ============================================================

/// fullScreenCover(item:)는 Identifiable(고유 id가 있는 값)을 요구해서 종류마다 id를 붙임
private enum HomeCover: Identifiable {
    case mapScreen(UUID?)         // 지도 화면 (처음 보여줄 장소)
    case addPlace(Place.Kind?)    // 장소 추가 (집 · 회사를 미리 채울 수 있음)
    case confirm(UUID)            // 층 확인 (어느 기록인지)

    var id: String {
        switch self {
        case .mapScreen(let placeID): "map-\(placeID?.uuidString ?? "all")"
        case .addPlace(let kind): "add-\(kind?.rawValue ?? "none")"
        case .confirm(let recordID): "confirm-\(recordID.uuidString)"
        }
    }
}

// ============================================================
// 홈 전용 작은 부품들
// ============================================================

/// 큰 층 카드 틀: 가운데 정렬 + 카드 머리 연파랑 그라데이션 130pt
/// <Content: View>: 안에 어떤 화면 조각이든 넣을 수 있게 하는 표시
private struct HomeHeroCard<Content: View>: View {
    let title: String
    // @ViewBuilder: 호출하는 쪽에서 { } 안에 여러 줄을 나열하면 한 덩어리로 묶어 줌
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(Palette.ink2)
            content
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: 24, leading: 20, bottom: 22, trailing: 20))
        .background(alignment: .top) {
            LinearGradient(
                colors: [Palette.blueLight, Palette.blueLight.opacity(0)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 130)
        }
        // 그라데이션이 카드 둥근 모서리 밖으로 삐져나오지 않게 카드 모양으로 자른 뒤 흰 카드에 얹음
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .card(padding: EdgeInsets())
    }
}

/// 화면에서 제일 큰 글자: 층 숫자 112 / 800 (기록이 없으면 연파랑 「–」)
private struct HomeBigNumber: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(Typo.bigFloor)
            .kerning(-112 * 0.055)   // 자간 -0.055em
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            // Pretendard 기본 줄 높이(글자 크기의 약 1.2배)를 시안의 줄 높이 1에 맞추려고 위아래를 줄임
            .padding(.vertical, -12)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

/// 층 동그라미 하나: 1:1 원, 최대 70. 선택이면 파랑 채움 + 흰 글자, 아니면 흰 원 + 옅은 테두리
private struct HomeFloorCircle: View {
    let floor: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(FloorLabel.text(for: floor))
                .font(Typo.cardTitle)
                .monospacedDigit()
                .foregroundStyle(isSelected ? Color.white : Palette.ink2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if isSelected {
                        Circle().fill(Palette.blue).blueShadow()
                    } else {
                        Circle()
                            .fill(Palette.card)
                            .overlay(Circle().strokeBorder(Palette.line, lineWidth: 1.5))
                    }
                }
                // 가로세로 1:1 (정사각형 안에 원)
                .aspectRatio(1, contentMode: .fit)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 70)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 추적 상태 점: 대기 = 회색, 추적 중 = 초록 + 연초록 고리 4pt
private struct HomeStatusDot: View {
    let isOn: Bool

    var body: some View {
        Circle()
            .fill(isOn ? Palette.green : Palette.ink3)
            .frame(width: 8, height: 8)
            // 고리는 배경으로 그려서 점 자리(8pt)는 그대로 → 켜지고 꺼질 때 글자가 밀리지 않음
            .background {
                if isOn {
                    Circle().fill(Palette.greenLight).frame(width: 16, height: 16)
                }
            }
    }
}

/// 추적 중 작은 상자: 위 이름(11 Ink3) + 아래 값(18 / 700)
private struct HomeMetricBox: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Typo.font(11, .medium, relativeTo: .caption2))
                .foregroundStyle(Palette.ink3)
            Text(value)
                .font(Typo.font(18, .bold, relativeTo: .title3))
                .kerning(-0.36)
                .monospacedDigit()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(Palette.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
