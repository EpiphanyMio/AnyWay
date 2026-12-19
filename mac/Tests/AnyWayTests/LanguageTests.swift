import XCTest
@testable import AnyWay

final class LanguageTests: XCTestCase {
    func testChoiceAndBundledResources() {
        XCTAssertEqual(AppLanguage.resolve("system", system: "zh-Hans"), "zh")
        XCTAssertEqual(AppLanguage.resolve("en", system: "zh-Hans"), "en")
        XCTAssertEqual(AppLanguage.resolve("zh", system: "fr"), "zh")
        XCTAssertEqual(AppLanguage.resolve(nil, system: "es"), "en")
        XCTAssertGreaterThan(AppLanguage.english.count, 570)
        XCTAssertEqual(AppLanguage.text("{0} 个点", ["1"], language: "en"), "1 point")
        XCTAssertEqual(AppLanguage.text("{0} 个点", ["2"], language: "en"), "2 points")
        XCTAssertEqual(AppLanguage.text("{0} 个点", ["0"], language: "zh"), "0 个点")
        XCTAssertEqual(AppLanguage.text("网络：{0} · {1}", ["Name {1}", "A"], language: "en"), "Network · Name {1} · A")
    }
}
