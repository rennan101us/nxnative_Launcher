import Foundation
import XCTest
@testable import NXNativeGUI

final class PortStagingTests: XCTestCase {
    func testMacPortKeepsInputsSeparateFromExistingBuild() throws {
        let fm = FileManager.default
        let fixture = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: fixture) }

        let original = fixture.appendingPathComponent("Game [01006A800016E000].nsp")
        let header = Data("PFS0".utf8)
        try header.write(to: original)
        let game = SelectableGame(id: "test", name: "Port Test", titleId: "01006A800016E000", files: [
            GameFileItem(url: original, name: "Base", sizeBytes: 4, type: .base, titleId: nil, versionString: nil)
        ])
        let staging = fixture.appendingPathComponent("Staging", isDirectory: true)
        let existingBuild = staging.appendingPathComponent("Port_Test/01006A800016E000_build", isDirectory: true)
        try fm.createDirectory(at: existingBuild, withIntermediateDirectories: true)
        let existingFile = existingBuild.deletingLastPathComponent().appendingPathComponent("keep.nsp")
        try header.write(to: existingFile)

        let workspace = try AppViewModel.prepareStagingWorkspace(for: game, platform: .macApp, stagingBaseDirectory: staging)
        let inputs = try XCTUnwrap(workspace.temporaryInputRoot)
        defer { try? fm.removeItem(at: inputs) }

        XCTAssertEqual(workspace.workDirectory?.path, existingBuild.path)
        XCTAssertEqual(workspace.gameDirectory.deletingLastPathComponent().path, inputs.path)
        let input = workspace.gameDirectory.appendingPathComponent(original.lastPathComponent)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: input.path), original.path)
        XCTAssertEqual(try Data(contentsOf: input), header)
        XCTAssertEqual(try Data(contentsOf: existingFile), header)

        let unknownGame = SelectableGame(id: "unknown", name: game.name, titleId: nil, files: game.files)
        let unknown = try AppViewModel.prepareStagingWorkspace(for: unknownGame, platform: .macApp, stagingBaseDirectory: staging)
        let unknownInputs = try XCTUnwrap(unknown.temporaryInputRoot)
        defer { try? fm.removeItem(at: unknownInputs) }
        XCTAssertEqual(unknown.workDirectory?.path, existingBuild.deletingLastPathComponent().appendingPathComponent("game_build").path)

        let survey = workspace.gameDirectory.appendingPathComponent("01006A800016E000_survey", isDirectory: true)
        try fm.createDirectory(at: survey, withIntermediateDirectories: false)
        try header.write(to: survey.appendingPathComponent("survey.md"))
        XCTAssertNil(BuildRunner.finishTemporaryInputs(inputs, gameDirectory: workspace.gameDirectory, workDirectory: workspace.workDirectory))
        XCTAssertFalse(fm.fileExists(atPath: inputs.path))
        let savedSurvey = existingBuild.deletingLastPathComponent().appendingPathComponent("01006A800016E000_survey/survey.md")
        XCTAssertEqual(try Data(contentsOf: savedSurvey), header)
        XCTAssertEqual(try Data(contentsOf: original), header)
    }
}
