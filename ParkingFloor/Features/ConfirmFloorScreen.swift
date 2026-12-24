import SwiftUI

/// 층 확인 화면
///
/// 판정이 확실하지 않을 때 "몇 층에 댔어?"를 묻고, 고른 층을 저장 + 그 높이를 이 장소 층고로 학습
/// 들어오는 길: 홈 「확인 필요」 칩 · 지도 시트 「층 수정」 · 알림 탭
struct ConfirmFloorScreen: View {
    let recordID: UUID

    // @ObservedObject: 저장소 값이 바뀌면 화면을 다시 그림
    @ObservedObject private var store = ParkingStore.shared
    // dismiss: 이 화면을 닫고 띄운 쪽으로 돌아가는 시스템 동작
    @Environment(\.dismiss) private var dismiss

    // @State: 이 화면 안에서만 쓰는 값
    /// 사용자가 목록에서 고른 층. nil이면 아직 안 건드림 → 판정 층을 미리 고른 것으로 봄
    @State private var picked: Int?
    /// 「맞아」 · 「지상이었어」를 누른 층. 값이 생기면 그 줄이 초록으로 바뀌고, 그 뒤 누르는 건 무시(저장은 한 번만)
    @State private var confirmedFloor: Int?
    /// 저장 직전의 기록. 저장하면 기록의 층이 바뀌어 사유 문장도 바뀌므로,
    /// 닫힐 때까지(0.4초) 원래 내용을 그대로 보여주려고 붙잡아 둠
    @State private var frozenRecord: ParkingRecord?

    var body: some View {
        Group {
            // ??: 앞의 값이 없으면(nil) 뒤의 값을 씀
            if let record = frozenRecord ?? store.history.first(where: { $0.id == recordID }) {
                content(record: record)
            } else {
                notFound
            }
        }
        .screenBackground()
    }

    // ============================================================
    // 화면 뼈대
    // ============================================================

    private func content(record: ParkingRecord) -> some View {
        let place = store.place(id: record.placeID)
        // 그 장소의 지하 층수 · 학습 표본으로 층별 예상 높이를 계산 (장소 없는 기록이면 기본 4층 · 3.5m)
        let estimator = FloorEstimator(
            basementCount: place?.basementCount ?? 4,
            samples: store.samples(for: record.placeID)
        )
        let expected = estimator.expectedDrops()
        // 목록은 B1부터 지하 층수까지 (옛 기록이 그보다 깊으면 그 층까지)
        let floors = Array(1...max(estimator.basementCount, record.floor))
        // 미리 고를 층: 판정 층. 지상(0)으로 판정된 기록이면 B1
        let selected = picked ?? max(1, record.floor)
        let reason = estimator.uncertaintyReason(
            dropMeters: record.dropMeters,
            rampCount: record.rampCount,
            imuConfirmedCount: record.imuConfirmedCount,
            floor: record.floor
        ) ?? "맞는 층을 골라주면 그 높이를 배워둘게"

        return VStack(spacing: 0) {
            closeBar
            titleBlock(placeName: place?.name ?? "장소 없음", record: record, reason: reason)
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(floors, id: \.self) { floor in
                        ConfirmFloorRow(
                            floor: floor,
                            expectedDrop: expected[floor],
                            look: look(of: floor, selected: selected)
                        ) {
                            picked = floor
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            // 아래 버튼 묶음을 목록 위에 띄움 (목록이 길면 버튼 뒤로 흐르며 바탕색으로 흐려짐)
            .safeAreaInset(edge: .bottom) {
                bottomButtons(selected: selected, record: record)
            }
        }
    }

    /// 왼쪽 위 닫기 X
    private var closeBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark", label: "닫기") { dismiss() }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    /// 「회사 · 11.04 18:40」 / 「몇 층에 댔어?」 / 왜 묻는지 한 문장
    private func titleBlock(placeName: String, record: ParkingRecord, reason: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(placeName) · \(ParkingRecord.stampFormatter.string(from: record.parkedAt))")
                .font(Typo.caption)
                .foregroundStyle(Palette.ink2)
                .monospacedDigit()
            Text("몇 층에 댔어?")
                .font(Typo.title)
                .kerning(-26 * 0.035)   // 자간 -0.035em
                .padding(.top, 4)
            Text(reason)
                .font(Typo.font(13.5, .medium, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink2)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    /// 주 버튼 「B2 맞아」(고른 층을 따라 글자가 바뀜) + 글자 버튼 「지상이었어」
    private func bottomButtons(selected: Int, record: ParkingRecord) -> some View {
        VStack(spacing: 6) {
            Button("\(FloorLabel.text(for: selected)) 맞아") { confirm(selected, record: record) }
                .buttonStyle(PrimaryButtonStyle())
            Button("지상이었어") { confirm(0, record: record) }
                .buttonStyle(TextButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        // 위는 투명 → 40% 지점부터 바탕색 (목록이 버튼 뒤로 자연스럽게 사라지게)
        .background(
            LinearGradient(
                stops: [
                    .init(color: Palette.bg.opacity(0), location: 0),
                    .init(color: Palette.bg, location: 0.4),
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    /// 기록을 못 찾았을 때 (오래돼서 기록 목록에서 밀려난 알림 등)
    private var notFound: some View {
        VStack(spacing: 0) {
            closeBar
            Spacer()
            Text("기록을 찾을 수 없어")
                .font(Typo.cardTitle)
                .foregroundStyle(Palette.ink2)
            Spacer()
        }
    }

    // ============================================================
    // 동작
    // ============================================================

    /// 줄 모양: 확인 누른 층 = 초록, 고른 층 = 파랑, 나머지 = 흰색
    private func look(of floor: Int, selected: Int) -> ConfirmFloorRow.Look {
        if let confirmedFloor { return floor == confirmedFloor ? .confirmed : .normal }
        return floor == selected ? .selected : .normal
    }

    /// 고른 층 저장 → (지하면) 그 줄을 0.4초 초록으로 → 닫고 → 홈 토스트
    private func confirm(_ floor: Int, record: ParkingRecord) {
        guard confirmedFloor == nil else { return }   // 두 번 눌려도 한 번만 저장
        frozenRecord = record
        store.applyUserFloor(floor, recordID: record.id)
        withAnimation(.easeOut(duration: 0.15)) { confirmedFloor = floor }

        let label = FloorLabel.text(for: floor)
        let message = floor == 0 ? "\(label) 저장" : "\(label) 저장 · 층 높이 배웠어"
        // 지상은 목록에 줄이 없어서 초록으로 보여줄 게 없으니 바로 닫음
        guard floor > 0 else {
            close(toast: message)
            return
        }
        // Task: 화면을 멈추지 않고 0.4초 기다린 뒤 닫음
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            close(toast: message)
        }
    }

    private func close(toast message: String) {
        dismiss()
        AppRouter.shared.showToast(message)
    }
}

/// 고르기 목록 한 줄: 왼쪽 층 · 오른쪽 그 층 예상 높이 「약 3.5m」. 높이 58, 모서리 16
private struct ConfirmFloorRow: View {
    enum Look {
        case normal      // 흰 바탕 + 옅은 테두리 1.5
        case selected    // 파랑 2 테두리 + 연파랑 바탕 + 파란 글자
        case confirmed   // 초록 2 테두리 + 연초록 바탕 + 초록 글자 (확인 직후 0.4초)
    }

    let floor: Int
    let expectedDrop: Double?
    let look: Look
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: action) {
            HStack {
                Text(FloorLabel.text(for: floor))
                    .font(Typo.font(16, .bold, relativeTo: .headline))
                Spacer()
                if let expectedDrop {
                    Text("약 \(String(format: "%.1f", expectedDrop))m")
                        .font(Typo.tag)
                        .foregroundStyle(look == .selected ? Palette.blue : Palette.ink3)
                }
            }
            .monospacedDigit()
            .foregroundStyle(textColor)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(backgroundColor, in: shape)
            // strokeBorder: 테두리를 모양 안쪽으로 그림 (바깥으로 두꺼워지지 않게)
            .overlay(shape.strokeBorder(borderColor, lineWidth: look == .normal ? 1.5 : 2))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(look == .normal ? [] : .isSelected)
    }

    private var textColor: Color {
        switch look {
        case .normal: Palette.ink
        case .selected: Palette.blue
        case .confirmed: Palette.green
        }
    }

    private var backgroundColor: Color {
        switch look {
        case .normal: Palette.card
        case .selected: Palette.blueLight
        case .confirmed: Palette.greenLight
        }
    }

    private var borderColor: Color {
        switch look {
        case .normal: Palette.line
        case .selected: Palette.blue
        case .confirmed: Palette.green
        }
    }
}
