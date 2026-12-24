import XCTest

/// 디자인 시안 대조용 화면 스냅샷
///
/// 앱을 PF_SNAPSHOT=<시나리오> 가짜 데이터로 띄우고 스크린샷을 남김.
/// - 결과는 테스트 리포트 첨부(XCTAttachment)로 항상 남고,
/// - xcodebuild에 TEST_RUNNER_SNAPSHOT_DIR=<폴더>를 주면 PNG 파일로도 저장
/// 픽셀 비교는 하지 않음 (지도 타일 · 시각 글자가 매번 달라서) → 사람이 시안과 나란히 보는 용도
final class SnapshotTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ scenario: String, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["PF_SNAPSHOT"] = scenario
        app.launchArguments += extraArguments
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        // 화면 전환 · 토스트 페이드가 끝날 시간
        sleep(2)
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url)
        }
    }

    func test_01_homeConfirmed() {
        let app = launch("home")
        XCTAssertTrue(app.staticTexts["B3"].waitForExistence(timeout: 10))
        snap(app, "01-home-confirmed")
    }

    func test_02_homeWorkNeedsCheck() {
        let app = launch("work")
        XCTAssertTrue(app.staticTexts["B2"].waitForExistence(timeout: 10))
        snap(app, "02-home-work-needs-check")
    }

    func test_03_homeTracking() {
        let app = launch("tracking")
        XCTAssertTrue(app.staticTexts["B3"].waitForExistence(timeout: 10))
        snap(app, "03-home-tracking")
    }

    func test_04_empty() {
        let app = launch("empty")
        XCTAssertTrue(app.staticTexts["아직 장소가 없어"].waitForExistence(timeout: 10))
        snap(app, "04-empty")
    }

    func test_05_confirmFloor() {
        let app = launch("confirm")
        XCTAssertTrue(app.staticTexts["몇 층에 댔어?"].waitForExistence(timeout: 10))
        snap(app, "05-confirm-floor")
    }

    func test_06_addPlaceRadiusStep() {
        let app = launch("home")
        let add = app.buttons["장소 추가"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let next = app.buttons["다음"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.buttons["200m"].waitForExistence(timeout: 5))
        snap(app, "06-add-place-radius")
    }

    func test_07_map() {
        let app = launch("home")
        let mapButton = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "지도 보기")).firstMatch
        XCTAssertTrue(mapButton.waitForExistence(timeout: 10))
        mapButton.tap()
        XCTAssertTrue(app.buttons["네이버 지도로 길 찾기"].waitForExistence(timeout: 5))
        snap(app, "07-map")
    }

    func test_08_homeAccessibilityLargeText() {
        let app = launch("home", extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.staticTexts["B3"].waitForExistence(timeout: 10))
        snap(app, "08-home-ax-large")
    }
}
