import NMapsMap
import SwiftUI
import CoreLocation

// ============================================================
// 지도 화면
// 네이버 지도 전체 화면 + 위쪽 「뒤로 · 장소 알약」 + 아래쪽 흰 시트
// 지도는 보는 용도라 판정 로직엔 손대지 않음
// ============================================================

struct MapScreen: View {
    /// 홈에서 고르고 들어온 장소 (nil이면 알약 「전체」로 시작)
    let initialPlaceID: UUID?

    // @ObservedObject: 저장소 값이 바뀌면(층 수정 등) 이 화면도 다시 그림
    @ObservedObject private var store = ParkingStore.shared
    // 층 수정 뒤 토스트를 이 화면 위에도 띄우려고 지켜봄 (홈은 이 화면 아래에 가려져 있음)
    @ObservedObject private var router = AppRouter.shared
    // dismiss: 이 화면을 띄운 쪽(홈)으로 돌아가는 동작
    @Environment(\.dismiss) private var dismiss

    /// 위쪽 알약 선택. nil = 「전체」 (모든 핀이 보이게), 장소 id = 그 장소로 카메라
    @State private var pillSelection: UUID?
    /// 아래 시트가 보여줄 대상
    @State private var target: SheetTarget? = nil
    /// 값이 생기면 층 확인 화면을 띄움
    @State private var confirmTarget: ConfirmTarget? = nil

    /// 시트가 보여줄 것: 장소 하나, 또는 장소 없이 찍힌 주차 기록 하나
    private enum SheetTarget: Equatable {
        case place(UUID)
        case record(UUID)
    }

    /// fullScreenCover(item:)는 Identifiable(고유 id가 있는 값)을 요구해서 기록 id를 한 번 감쌈
    private struct ConfirmTarget: Identifiable {
        let id: UUID
    }

    init(initialPlaceID: UUID?) {
        self.initialPlaceID = initialPlaceID
        // _이름 = State(initialValue:): @State의 처음 값을 init에서 정하는 문법
        _pillSelection = State(initialValue: initialPlaceID)
        // 시트 처음 대상: 받은 장소 → 없으면 첫 장소 → 장소가 하나도 없으면 장소 밖 최근 기록
        let store = ParkingStore.shared
        if let placeID = initialPlaceID ?? store.places.first?.id {
            _target = State(initialValue: .place(placeID))
        } else if let orphan = store.latest(for: nil) {
            _target = State(initialValue: .record(orphan.id))
        }
    }

    var body: some View {
        // ZStack: 겹쳐 쌓기. 맨 아래 지도, 그 위에 아래쪽 시트
        ZStack(alignment: .bottom) {
            NaverMapView(
                pins: pins,
                interactive: true,
                camera: pillSelection.map { MapCamera.place($0) } ?? .fitAll,
                onPinTap: { selectPin($0) },
                // 아래 시트가 왼쪽 아래 로고를 덮으니, 위쪽 알약 줄 바로 아래 오른쪽으로 옮김
                logoAlign: .rightTop,
                logoMargin: UIEdgeInsets(top: 112, left: 0, bottom: 0, right: 12)
            )
            .ignoresSafeArea()

            if let content = sheetContent {
                MapBottomSheet(
                    place: content.place,
                    record: content.record,
                    onDirections: { openDirections(place: content.place, record: content.record) },
                    onEditFloor: { recordID in confirmTarget = ConfirmTarget(id: recordID) }
                )
                // 흰 시트가 화면 맨 아래 끝(홈 막대 영역)까지 닿게
                .ignoresSafeArea(edges: .bottom)
            }
        }
        .overlay(alignment: .top) { topBar }
        .foregroundStyle(Palette.ink)
        // 알약에서 장소를 고르면 시트도 그 장소로
        .onChange(of: pillSelection) { _, placeID in
            if let placeID { target = .place(placeID) }
        }
        .fullScreenCover(item: $confirmTarget) { item in
            ConfirmFloorScreen(recordID: item.id)
        }
        .routerToast(router)
    }

    // ============================================================
    // 위: 뒤로 동그라미 + 장소 알약
    // ============================================================

    private var topBar: some View {
        HStack(spacing: 10) {
            CircleIconButton(systemName: "chevron.left", label: "뒤로") { dismiss() }
            Spacer(minLength: 0)
            // ViewThatFits: 알약이 한 줄에 들어가면 그대로, 넘치면 가로로 밀어서 보게
            ViewThatFits(in: .horizontal) {
                placePills
                ScrollView(.horizontal, showsIndicators: false) { placePills }
                    .scrollClipDisabled()   // 알약 그림자가 잘리지 않게
            }
            Spacer(minLength: 0)
            // 오른쪽 빈 자리 (뒤로 버튼과 같은 폭 → 알약이 화면 가운데에 옴)
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 알약 「전체 | 집 | 회사 …」. 항목 타입 UUID?: nil이 「전체」
    private var placePills: some View {
        PillGroup(
            items: pillItems,
            selection: $pillSelection,
            label: { id in
                guard let id else { return "전체" }
                return store.place(id: id)?.name ?? ""
            }
        )
    }

    private var pillItems: [UUID?] {
        [nil] + store.places.map { Optional($0.id) }
    }

    // ============================================================
    // 핀 · 선택
    // ============================================================

    /// 장소 핀 전부 + 장소마다 최근 주차 핀 + 장소 밖 최근 기록 핀
    private var pins: [MapPin] {
        var pins = store.places.map { MapPin.place($0) }
        for place in store.places {
            if let record = store.latest(for: place.id) {
                pins.append(.parking(record, place))
            }
        }
        if let orphan = store.latest(for: nil) {
            pins.append(.parking(orphan, nil))
        }
        return pins
    }

    /// 핀을 누르면 시트를 그 장소(또는 장소 없는 기록)로 바꿈. 카메라는 그대로 둠
    private func selectPin(_ pin: MapPin) {
        switch pin {
        case .place(let place):
            target = .place(place.id)
        case .parking(let record, let place):
            target = place.map { SheetTarget.place($0.id) } ?? .record(record.id)
        }
    }

    /// 시트에 보여줄 장소 · 기록을 저장소에서 찾아옴. 못 찾으면 시트를 숨김
    private var sheetContent: (place: Place?, record: ParkingRecord?)? {
        switch target {
        case .place(let id)?:
            guard let place = store.place(id: id) else { return nil }
            return (place, store.latest(for: id))
        case .record(let id)?:
            guard let record = store.history.first(where: { $0.id == id }) else { return nil }
            return (nil, record)
        case nil:
            return nil
        }
    }

    /// 길 찾기: 주차 핀 좌표가 있으면 그곳, 없으면 장소 좌표
    private func openDirections(place: Place?, record: ParkingRecord?) {
        guard let coordinate = record?.coordinate ?? place?.coordinate else { return }
        NaverDirections.open(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            name: place?.name ?? "내 차"
        )
    }
}

// ============================================================
// 아래 흰 시트: 손잡이 · 장소 이름 · 「B3」 + 「2시간 17분 전」 · 반경 · 길 찾기 · 층 수정
// ============================================================

private struct MapBottomSheet: View {
    let place: Place?
    let record: ParkingRecord?
    let onDirections: () -> Void
    let onEditFloor: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 손잡이 40×4
            Capsule()
                .fill(Palette.line)
                .frame(width: 40, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)

            Text(place?.name ?? "장소 밖 주차")
                .font(Typo.caption)
                .foregroundStyle(Palette.ink2)

            if let record {
                // firstTextBaseline: 큰 숫자와 작은 시간 글자의 글자 바닥선을 맞춤
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(record.floorLabel)
                        .font(Typo.sheetNumber)
                        .tracking(-1.36)
                        .monospacedDigit()
                    // style: .relative → 「2시간 17분」처럼 지금부터 얼마 전인지 저절로 바뀌는 글자
                    Text("\(Text(record.parkedAt, style: .relative)) 전")
                        .font(Typo.font(15, .semibold))
                        .foregroundStyle(Palette.ink2)
                        .monospacedDigit()
                }
                .padding(.top, 2)
            } else {
                Text("아직 주차 기록이 없어")
                    .font(Typo.cardTitle)
                    .padding(.top, 4)
            }

            Text(metaLine)
                .font(Typo.tag)
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .padding(.top, 4)

            // 좌표를 하나도 모르는 옛 장소 밖 기록이면 길 찾기를 숨김
            if record?.coordinate != nil || place != nil {
                Button("네이버 지도로 길 찾기", action: onDirections)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 16)
            }

            if let record {
                Button("층 수정") { onEditFloor(record.id) }
                    .buttonStyle(TextButtonStyle())
                    .padding(.top, 6)
            }
        }
        .padding(EdgeInsets(top: 12, leading: 20, bottom: 34, trailing: 20))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            // 윗모서리만 28로 둥근 흰 판 + 위쪽으로 번지는 그림자
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                .fill(Palette.card)
                .shadow(color: Color(red: 44 / 255, green: 62 / 255, blue: 128 / 255).opacity(0.14), radius: 20, x: 0, y: -10)
        )
    }

    /// 장소면 「지하주차장 입구 기준 · 반경 200m」, 장소 밖 기록이면 기록 꼬리표
    private var metaLine: String {
        if let place {
            return "지하주차장 입구 기준 · 반경 \(Int(place.radius))m"
        }
        return record?.metaText ?? ""
    }
}
