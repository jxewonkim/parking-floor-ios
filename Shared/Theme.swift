import SwiftUI

// ============================================================
// 디자인 토큰 (DESIGN.md와 같은 값). 앱과 위젯이 같이 씀
// ============================================================

extension Color {
    /// "#3B5BFF" 같은 16진수 색을 SwiftUI 색으로
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum Palette {
    static let bg = Color(hex: 0xF4F6FB)          // 화면 배경
    static let card = Color.white                  // 카드 · 알약 묶음 · 시트
    static let blue = Color(hex: 0x3B5BFF)         // 큰 숫자 · 주 버튼 · 선택 · 장소 핀
    static let blueLight = Color(hex: 0xEEF2FF)    // 카드 머리 그라데이션 · 칩 · 보조 버튼
    static let blueMid = Color(hex: 0xD6DFFF)      // 비활성 숫자 「–」 · 남은 단계 점
    static let ink = Color(hex: 0x141A2E)          // 제목 · 본문
    static let ink2 = Color(hex: 0x5B6578)         // 설명
    static let ink3 = Color(hex: 0x98A2B8)         // 꼬리표 · 시각
    static let green = Color(hex: 0x1FB26A)        // 확인됨
    static let greenLight = Color(hex: 0xE6F7EE)
    static let orange = Color(hex: 0xF0862B)       // 확인 필요
    static let orangeLight = Color(hex: 0xFFF1E4)
    static let navy = Color(hex: 0x1E2440)         // 주차 핀 · 토스트
    static let line = Color(hex: 0x141A2E).opacity(0.08)   // 안쪽 테두리
}

/// Pretendard 굵기별 글꼴 (번들에 Medium · SemiBold · Bold · ExtraBold 4개만 넣음)
enum Typo {
    enum Weight: String {
        case medium = "Pretendard-Medium"        // 500
        case semibold = "Pretendard-SemiBold"    // 600
        case bold = "Pretendard-Bold"            // 700
        case heavy = "Pretendard-ExtraBold"      // 800
    }

    /// relativeTo: 사용자가 큰 글자를 켜면 같이 커지도록 기준 글자 스타일을 지정
    static func font(_ size: CGFloat, _ weight: Weight, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    static let bigFloor = font(112, .heavy, relativeTo: .largeTitle)   // 큰 층 숫자
    static let sheetNumber = font(34, .heavy, relativeTo: .title)      // 시트 숫자
    static let title = font(26, .heavy, relativeTo: .title2)           // 화면 제목
    static let button = font(16, .bold, relativeTo: .headline)         // 주 버튼
    static let cardTitle = font(17, .bold, relativeTo: .headline)      // 카드 제목 · 층 동그라미
    static let body = font(15, .medium)                                // 본문
    static let caption = font(13, .medium, relativeTo: .subheadline)   // 설명
    static let tag = font(12.5, .medium, relativeTo: .footnote)        // 꼬리표 · 시각
    static let chip = font(12.5, .semibold, relativeTo: .footnote)     // 칩
}

/// 카드 그림자 한 종류 + 파란 알약 그림자 한 종류
extension View {
    func cardShadow() -> some View {
        shadow(color: Color(red: 44 / 255, green: 62 / 255, blue: 128 / 255).opacity(0.08), radius: 14, x: 0, y: 8)
    }

    func blueShadow() -> some View {
        shadow(color: Palette.blue.opacity(0.3), radius: 10, x: 0, y: 8)
    }
}
