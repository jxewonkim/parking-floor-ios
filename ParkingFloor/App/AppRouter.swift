import Foundation
import Combine

/// 화면 밖에서 생긴 일을 화면으로 전달하는 곳
/// - 알림 탭 → 층 확인 화면 열기 (pendingConfirmRecordID)
/// - 아래쪽 토스트 문구 ("B2 저장 · 층 높이 배웠어")
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    /// 값이 생기면 홈이 층 확인 화면을 띄우고, 띄운 뒤 nil로 되돌림
    @Published var pendingConfirmRecordID: UUID?
    @Published private(set) var toast: String?

    private var toastTask: Task<Void, Never>?

    /// 토스트를 2초 보여주고 자동으로 숨김 (새 토스트가 오면 이전 것을 바로 교체)
    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}
