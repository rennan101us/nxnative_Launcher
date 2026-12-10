import Foundation
import XCTest
@testable import NXNativeGUI

final class FallbackIconTests: XCTestCase {
    func testCoverGoesToEnginesThatTakeFallbackIcon() throws {
        let fm = FileManager.default
        let fixture = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: fixture.appendingPathComponent("dump/base/exefs"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fixture) }
        try Data().write(to: fixture.appendingPathComponent("dump/base/exefs/main.npdm"))
        let cover = fixture.appendingPathComponent("cover.jpg")

        func arguments(engine: String) throws -> [String] {
            let script = fixture.appendingPathComponent("build_ipa_from_nsp.py")
            try engine.write(to: script, atomically: true, encoding: .utf8)
            return BuildRunner.buildCommandConfiguration(
                scriptPath: script.path, gameDirectory: fixture.appendingPathComponent("dump"), prodKeysPath: "",
                platform: .macApp, customOutputFolder: fixture, appName: "Game", bundleId: nil, language: nil,
                showFps: false, keepExtracted: true, surveyOnly: false, fallbackIcon: cover
            ).arguments
        }

        let current = try arguments(engine: "ap.add_argument('--fallback-icon')")
        let i = try XCTUnwrap(current.firstIndex(of: "--fallback-icon"))
        XCTAssertEqual(current[i + 1], cover.path)
        XCTAssertFalse(try arguments(engine: "ap.add_argument('--icon')").contains("--fallback-icon"))   // an older engine would refuse it
    }
}
