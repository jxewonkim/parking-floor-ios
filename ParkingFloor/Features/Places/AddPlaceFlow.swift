import SwiftUI
import CoreLocation

// ============================================================
// 장소 추가 · 편집 3단계
// 1 위치: 지도를 끌어서 가운데 핀을 지하주차장 입구에 맞춤
// 2 반경: 이 원 안에 들어오면 주차 기록이 자동으로 시작
// 3 이름: 집 · 회사 · 직접 입력 + 지하 몇 층까지 있는지
// 저장하면 장소와 지오펜스(원)를 같이 등록
// ============================================================

struct AddPlaceFlow: View {
    /// 단계. rawValue(enum에 붙인 숫자 값) = 단계 번호
    private enum Step: Int, CaseIterable {
        case location = 1, radius, name

        var title: String {
            switch self {
            case .location: "위치"
            case .radius: "반경"
            case .name: "이름"
            }
        }
    }

    /// 서울시청. 기기가 아는 위치가 하나도 없을 때 지도를 여기서 시작
    private static let fallbackCenter = CLLocationCoordinate2D(latitude: 37.5666, longitude: 126.9784)
    private static let baseRadiusOptions = [150, 200, 300, 400]

    /// 편집할 장소 (nil이면 새로 추가)
    private let editing: Place?
    /// 저장할 장소 id. 편집이면 원래 id를 그대로 써야 그 장소의 기록 · 층 학습이 이어짐
    private let placeID: UUID

    // @ObservedObject: 위치 권한이 바뀌거나 토스트가 생기면 화면을 다시 그림
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var router = AppRouter.shared
    // dismiss: 이 화면을 띄운 쪽(홈 · 설정)으로 돌아가는 동작
    @Environment(\.dismiss) private var dismiss
    // @FocusState: 글자 입력칸에 커서가 있는지 (직접 입력을 고르면 바로 키보드를 띄우려고)
    @FocusState private var nameFieldFocused: Bool

    @State private var step: Step = .location
    /// 지도 가운데 좌표 = 장소 위치 (1단계에서 지도를 끌다 멈출 때마다 갱신)
    @State private var center: CLLocationCoordinate2D
    /// 지도 카메라 이동 요청. 「지금 위치로」를 누를 때만 바꿈 (끌기만 할 땐 그대로 둬야 지도가 안 튐)
    @State private var camera: MapCamera
    @State private var radius: Int
    @State private var kind: Place.Kind
    @State private var customName: String
    @State private var basementCount: Int
    /// 권한 창을 띄운 뒤 허용되면 이어서 지금 위치로 옮길지
    @State private var wantsCurrentLocation = false
    @State private var isLocating = false
    @State private var isSaving = false

    init(editing: Place? = nil, initialKind: Place.Kind? = nil) {
        self.editing = editing
        placeID = editing?.id ?? UUID()
        // 지도 시작 위치: 편집 중인 장소 → 기기가 마지막으로 알던 위치 → 서울시청
        let start = editing?.coordinate
            ?? LocationService.shared.lastKnownLocation?.coordinate
            ?? Self.fallbackCenter
        // _이름 = State(initialValue:): @State의 처음 값을 init에서 정하는 문법
        _center = State(initialValue: start)
        _camera = State(initialValue: .center(latitude: start.latitude, longitude: start.longitude))
        _radius = State(initialValue: editing.map { Int($0.radius.rounded()) } ?? 200)
        let startKind = editing?.kind ?? initialKind ?? Self.suggestedKind()
        _kind = State(initialValue: startKind)
        _customName = State(initialValue: startKind == .other ? (editing?.name ?? "") : "")
        _basementCount = State(initialValue: editing?.basementCount ?? 4)
    }

    /// 새 장소 기본 이름: 아직 없는 것 중 집 → 회사 순서, 둘 다 있으면 직접 입력
    private static func suggestedKind() -> Place.Kind {
        let used = Set(ParkingStore.shared.places.map(\.kind))
        return [Place.Kind.home, .work].first { !used.contains($0) } ?? .other
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            stepContent
        }
        // 토스트를 아래 버튼 위쪽에 띄우려고 safeAreaInset보다 먼저 붙임
        .routerToast(router)
        // safeAreaInset: 아래 「다음」 버튼 자리만큼 내용이 위로 비켜 앉게 함
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .screenBackground()
        .onChange(of: location.authorization) { _, status in
            // 권한 창에서 허용을 누르면, 기다리던 「지금 위치로」를 이어서 실행
            guard wantsCurrentLocation, status == .authorizedWhenInUse || status == .authorizedAlways else { return }
            wantsCurrentLocation = false
            moveToCurrentLocation()
        }
    }

    // ============================================================
    // 위: 닫기 X + 단계 점 「1 위치 · 2 반경 · 3 이름」
    // ============================================================

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleIconButton(systemName: "xmark", label: "닫기") { dismiss() }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    // 점 사이 가는 선 18×1
                    if item != .location {
                        Rectangle().fill(Palette.line).frame(width: 18, height: 1)
                    }
                    stepDot(item)
                }
            }
            Spacer(minLength: 0)
            // 오른쪽 빈 자리 (닫기 버튼과 같은 폭 → 단계 점이 화면 가운데에 옴)
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 단계 점 하나. 끝남 = 파란 점 + 체크, 지금 = 파란 점 + 굵은 글자, 남음 = 연파랑 점
    /// 끝난 단계는 눌러서 돌아갈 수 있음 (위치를 다시 맞추고 싶을 때)
    @ViewBuilder
    private func stepDot(_ item: Step) -> some View {
        let isDone = item.rawValue < step.rawValue
        let isCurrent = item == step
        // 화면 읽기(VoiceOver)용 문장: "2단계 반경 지금"
        let state = isDone ? " 끝남" : (isCurrent ? " 지금" : "")
        let spokenLabel = "\(item.rawValue)단계 \(item.title)\(state)"
        let dot = HStack(spacing: 5) {
            ZStack {
                Circle().fill(isDone || isCurrent ? Palette.blue : Palette.blueMid)
                if isDone {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy))
                } else {
                    Text("\(item.rawValue)").font(Typo.font(11, .bold)).monospacedDigit()
                }
            }
            .foregroundStyle(isDone || isCurrent ? Color.white : Palette.blue)
            .frame(width: 18, height: 18)

            Text(item.title)
                .font(Typo.font(12, isCurrent ? .bold : .medium))
                .foregroundStyle(isCurrent ? Palette.ink : Palette.ink3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)

        if isDone {
            Button { goBack(to: item) } label: { dot }
                .buttonStyle(.plain)
                .accessibilityHint("눌러서 이 단계로 돌아가")
        } else {
            dot
        }
    }

    // ============================================================
    // 단계별 내용
    // ============================================================

    // @ViewBuilder: switch 갈래마다 다른 화면을 돌려줄 수 있게 해 주는 표시
    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .location: locationStep
        case .radius: radiusStep
        case .name: nameStep
        }
    }

    /// 1 위치: 지도 가운데 고정 핀 + 아래 흰 알약 「지금 위치로」
    private var locationStep: some View {
        VStack(spacing: 14) {
            NaverMapView(
                pins: [],
                interactive: true,
                camera: camera,
                onCameraIdle: { center = $0 }
            )
            .overlay {
                // 지도 위에 그린 고정 핀 (지도 마커가 아님). 핀 꼬리 끝이 지도 정가운데에 오게
                // alignmentGuide: 이 그림의 "가운데" 기준을 꼬리 끝(그림 맨 아래)으로 옮김
                PlacePinView(initial: draftPlace.initial)
                    .alignmentGuide(VerticalAlignment.center) { $0[.bottom] }
                    .allowsHitTesting(false)   // 핀을 잡아도 지도가 끌리게
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .bottom) {
                currentLocationButton.padding(.bottom, 12)
            }

            VStack(alignment: .leading, spacing: 0) {
                caption("위치", detail: "지도를 끌어서 맞춰")
                footnote("핀을 지하주차장 입구에 맞춰줘. 다음 단계에서 이 자리를 중심으로 원을 그려.", topPadding: 0)
            }
            .card()
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
    }

    /// 2 반경: 고른 위치에 반경 고리 + 반경 알약
    private var radiusStep: some View {
        VStack(spacing: 14) {
            // 손으로 확대 · 축소해서 큰 원(400m)도 다 볼 수 있게 움직이는 지도로 둠
            NaverMapView(
                pins: [.place(draftPlace)],
                ring: MapRing(latitude: center.latitude, longitude: center.longitude, radius: Double(radius)),
                interactive: true,
                camera: .center(latitude: center.latitude, longitude: center.longitude)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(alignment: .leading, spacing: 0) {
                caption("반경", detail: "이 안에 들어오면 기록 시작")
                ChoicePills(items: radiusOptions, selection: $radius) { "\($0)m" }
                footnote("주차장 입구보다 넉넉히 바깥에서 시작되게 200m 정도가 좋아. 앱이 꺼져 있어도 이 원에 들어오면 깨어나.")
            }
            .card()
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
    }

    /// 3 이름: 집 · 회사 · 직접 입력 + 지하 층수
    private var nameStep: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 0) {
                    caption("이름", detail: "알약에 이렇게 보여")
                    ChoicePills(items: Place.Kind.allCases, selection: $kind) { kind in
                        kind == .other ? "직접 입력" : kind.defaultName
                    }
                    if kind == .other {
                        TextField("이름", text: $customName, prompt: Text("이름을 적어줘").foregroundStyle(Palette.ink3))
                            .font(Typo.body)
                            .focused($nameFieldFocused)
                            .submitLabel(.done)
                            .padding(.horizontal, 16)
                            .frame(height: 48)
                            .background(Palette.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .padding(.top, 12)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 0) {
                    caption("지하 층수", detail: "지하 몇 층까지 있어?")
                    ChoicePills(items: Array(NotificationManager.basementCountOptions), selection: $basementCount) { "\($0)" }
                }
                .card()
            }
            // 여백을 스크롤 안쪽에 둬야 카드 그림자가 가장자리에서 잘리지 않음
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        // 직접 입력을 고르면 바로 키보드, 다른 걸 고르면 키보드 내림
        .onChange(of: kind) { _, newKind in
            nameFieldFocused = newKind == .other
        }
    }

    // ============================================================
    // 아래: 주 버튼 「다음」 → 마지막 「저장」
    // ============================================================

    private var bottomBar: some View {
        Button(primaryTitle) { advance() }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(step == .name && (draftName.isEmpty || isSaving))
            .padding(EdgeInsets(top: 16, leading: 20, bottom: 8, trailing: 20))
            .background(
                // 위는 투명 → 아래로 갈수록 바탕색 (스크롤 내용이 버튼 뒤로 자연스럽게 사라지게)
                LinearGradient(
                    stops: [.init(color: Palette.bg.opacity(0), location: 0), .init(color: Palette.bg, location: 0.4)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
    }

    private var primaryTitle: String {
        step == .name ? "저장" : "다음"
    }

    // ============================================================
    // 카드 안 글자 도우미
    // ============================================================

    /// 카드 머리 줄: 왼쪽 「반경」 · 오른쪽 작게 「이 안에 들어오면 기록 시작」
    private func caption(_ title: String, detail: String) -> some View {
        HStack {
            Text(title)
                .font(Typo.caption)
                .foregroundStyle(Palette.ink2)
            Spacer(minLength: 8)
            Text(detail)
                .font(Typo.font(12, .medium, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
        }
        .padding(.bottom, 12)
    }

    /// 카드 아래 설명 글 (12.5, Ink3, 줄 간격 넉넉히)
    private func footnote(_ text: String, topPadding: CGFloat = 12) -> some View {
        Text(text)
            .font(Typo.tag)
            .foregroundStyle(Palette.ink3)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)   // 줄이 잘리지 않고 아래로 늘어나게
            .padding(.top, topPadding)
    }

    // ============================================================
    // 값 · 동작
    // ============================================================

    /// 반경 알약 목록. 예전에 다른 반경(예: 250m)으로 저장한 장소면 그 값도 넣어서 그대로 고를 수 있게
    private var radiusOptions: [Int] {
        guard let editing else { return Self.baseRadiusOptions }
        return Array(Set(Self.baseRadiusOptions + [Int(editing.radius.rounded())])).sorted()
    }

    /// 저장될 이름 (직접 입력이면 앞뒤 빈칸을 뺀 글자)
    private var draftName: String {
        kind == .other ? customName.trimmingCharacters(in: .whitespacesAndNewlines) : kind.defaultName
    }

    /// 지금까지 고른 값으로 만든 장소
    private var draftPlace: Place {
        Place(
            id: placeID,
            name: draftName,
            kind: kind,
            latitude: center.latitude,
            longitude: center.longitude,
            radius: Double(radius),
            basementCount: basementCount
        )
    }

    private func advance() {
        switch step {
        case .location: step = .radius
        case .radius: step = .name
        case .name: save()
        }
    }

    private func goBack(to target: Step) {
        nameFieldFocused = false
        // 1단계 지도는 새로 만들어지므로, 마지막으로 맞춰 둔 자리에서 다시 시작하게
        if target == .location {
            camera = .center(latitude: center.latitude, longitude: center.longitude)
        }
        step = target
    }

    /// 「지금 위치로」: 권한을 아직 안 물어봤으면 먼저 묻고, 허용되면 이어서 이동
    private func requestCurrentLocation() {
        switch location.authorization {
        case .notDetermined:
            wantsCurrentLocation = true
            location.requestAuthorization()
        case .denied, .restricted:
            router.showToast("설정에서 위치 권한을 켜줘")
        default:
            moveToCurrentLocation()
        }
    }

    private func moveToCurrentLocation() {
        isLocating = true
        // Task: 위치를 받는 동안 화면이 멈추지 않게 따로 기다림
        Task {
            defer { isLocating = false }   // 성공이든 실패든 끝나면 빙글이를 끔
            do {
                let here = try await location.currentLocation()
                center = here.coordinate
                camera = .center(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude)
            } catch {
                router.showToast("지금 위치를 못 찾았어")
            }
        }
    }

    /// 저장: 장소 + 지오펜스 등록. 지금 그 원 안이면 insideNow → 저장하자마자 추적이 켜지지 않게
    private func save() {
        guard !isSaving else { return }
        isSaving = true
        let place = draftPlace
        let insideNow = PlaceGeofence.isInside(place, location: location.lastKnownLocation)
        Task {
            if editing == nil {
                await PlaceGeofence.shared.addPlace(place, insideNow: insideNow)
            } else {
                await PlaceGeofence.shared.updatePlace(place, insideNow: insideNow)
            }
            router.showToast("\(place.name) 저장했어")
            dismiss()
        }
    }

    // ============================================================
    // 「지금 위치로」 흰 알약
    // ============================================================

    private var currentLocationButton: some View {
        Button { requestCurrentLocation() } label: {
            HStack(spacing: 6) {
                if isLocating {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "location.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.blue)
                }
                Text("지금 위치로")
                    .font(Typo.font(14, .semibold))
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Palette.card, in: Capsule())
            .cardShadow()
        }
        .buttonStyle(.plain)
        .disabled(isLocating)
    }
}

/// 카드 안 회색 알약 줄 (반경 · 이름 · 지하 층수). 칸을 똑같이 나눠 갖고, 선택은 파랑 채움 흰 글자
/// <Item: Hashable>: 숫자든 장소 종류든 서로 구별만 되면 무엇이든 담을 수 있다는 뜻
private struct ChoicePills<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let isSelected = item == selection
                Button { selection = item } label: {
                    Text(label(item))
                        .font(Typo.font(14, .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(isSelected ? Color.white : Palette.ink2)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(isSelected ? Palette.blue : Palette.bg, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}
