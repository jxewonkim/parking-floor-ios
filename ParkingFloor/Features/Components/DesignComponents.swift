import SwiftUI

// ============================================================
// 화면들이 같이 쓰는 부품 (DESIGN.md 컴포넌트 절)
// ============================================================

extension View {
    /// 흰 카드: 모서리 22 + 카드 그림자 한 종류
    func card(padding: EdgeInsets = EdgeInsets(top: 18, leading: 20, bottom: 18, trailing: 20)) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .cardShadow()
    }

    /// 화면 바탕 (#F4F6FB) + 기본 글자색
    func screenBackground() -> some View {
        background(Palette.bg.ignoresSafeArea())
            .foregroundStyle(Palette.ink)
    }
}

/// 흰 알약 묶음 (장소 고르기 · 반경 · 지하 층수). 선택은 파랑 채움 흰 글자
struct PillGroup<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String
    /// 맨 끝 「+」 버튼 (장소 추가). nil이면 안 보임
    var onAdd: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                Button { selection = item } label: {
                    Text(label(item))
                        .font(Typo.font(14, .semibold))
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .foregroundStyle(item == selection ? Color.white : Palette.ink2)
                        .background(item == selection ? Palette.blue : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if let onAdd {
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Palette.blue)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("장소 추가")
            }
        }
        .padding(4)
        .background(Palette.card, in: Capsule())
        .cardShadow()
    }
}

/// 주 버튼: 파란 알약 높이 56 (화면마다 한 군데만). 비활성이면 BlueMid 바탕 · 그림자 없음
struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat = 56

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(configuration: configuration, height: height)
    }

    // .disabled() 상태는 Environment로만 읽을 수 있어서 안쪽 View에서 처리
    private struct PrimaryButtonBody: View {
        let configuration: Configuration
        let height: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Typo.button)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(isEnabled ? Palette.blue : Palette.blueMid, in: Capsule())
                .shadow(color: isEnabled ? Palette.blue.opacity(0.3) : .clear, radius: 10, x: 0, y: 8)
                .opacity(configuration.isPressed ? 0.85 : 1)
        }
    }
}

/// 보조 버튼: 연파랑 바탕 + 파란 글자
struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 48

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.font(14, .bold))
            .foregroundStyle(Palette.blue)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(Palette.blueLight, in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// 글자 버튼: Ink2 14 / 600
struct TextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.font(14, .semibold))
            .foregroundStyle(Palette.ink2)
            .frame(maxWidth: .infinity, minHeight: 36)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 흰 동그라미 아이콘 버튼 40 (뒤로 · 닫기 · 설정)
struct CircleIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .frame(width: 40, height: 40)
                .background(Palette.card, in: Circle())
                .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 상태 칩: 높이 30, 점 7 + 글자 12.5 / 600
struct StatusChip: View {
    enum Kind {
        case confirmed      // 확인됨 (초록)
        case needsCheck     // 확인 필요 (주황, 버튼)
        case autoMatched    // 기압·IMU 일치 (파랑)

        var text: String {
            switch self {
            case .confirmed: "확인됨"
            case .needsCheck: "확인 필요 · 눌러서 고르기"
            case .autoMatched: "기압·IMU 일치"
            }
        }

        var colors: (foreground: Color, background: Color) {
            switch self {
            case .confirmed: (Palette.green, Palette.greenLight)
            case .needsCheck: (Palette.orange, Palette.orangeLight)
            case .autoMatched: (Palette.blue, Palette.blueLight)
            }
        }

        /// 기록 상태로 칩 고르기 (사용자 확인 > 신뢰도 낮음 > 자동 일치)
        static func of(_ record: ParkingRecord) -> Kind {
            if record.isUserConfirmed { return .confirmed }
            return record.confidence == .low ? .needsCheck : .autoMatched
        }
    }

    let kind: Kind

    var body: some View {
        HStack(spacing: 6) {
            Circle().frame(width: 7, height: 7)
            Text(kind.text).font(Typo.chip)
        }
        .foregroundStyle(kind.colors.foreground)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(kind.colors.background, in: Capsule())
    }
}

/// 아래쪽 토스트: 남색 알약, 흰 13 / 600, 0.2초 페이드
struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Typo.font(13, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Palette.navy, in: Capsule())
            .shadow(color: Palette.navy.opacity(0.3), radius: 12, y: 10)
    }
}

extension View {
    /// 화면 아래에 AppRouter 토스트를 띄움
    func routerToast(_ router: AppRouter) -> some View {
        overlay(alignment: .bottom) {
            if let message = router.toast {
                ToastView(message: message)
                    .padding(.bottom, 32)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: router.toast)
    }
}
