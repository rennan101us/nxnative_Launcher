import Foundation
import XCTest
@testable import NXNativeGUI

final class BuildStorageTests: XCTestCase {
    func testWideBlockCountsAndOverflow() {
        XCTAssertEqual(BuildStorage.bytes(blocks: 0, blockSize: 1024), 0)
        XCTAssertEqual(BuildStorage.bytes(blocks: 12_893_618_600, blockSize: 1024), 13_203_065_446_400)
        XCTAssertEqual(BuildStorage.bytes(blocks: UInt64(Int64.max) + 1, blockSize: 1), Int64.max)
        XCTAssertEqual(BuildStorage.bytes(blocks: UInt64.max, blockSize: 4096), Int64.max)
    }

    func testMissingDirectoryUsesNearestExistingParent() {
        let parent = FileManager.default.temporaryDirectory
        let destination = parent.appendingPathComponent(UUID().uuidString).appendingPathComponent("output")
        let storage = BuildStorage(destination, role: "Output", requiredBytes: 1)
        XCTAssertGreaterThan(storage.availableBytes ?? 0, 0)
        XCTAssertNil(storage.problem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(BuildStorage(destination, role: "Output", requiredBytes: Int64.max).problem, .insufficient)
    }

    func testDisconnectedVolumeDoesNotUseSystemDisk() {
        let output = URL(fileURLWithPath: "/Volumes/\(UUID().uuidString)/output")
        let storage = BuildStorage(output, role: "Output")
        XCTAssertNil(storage.availableBytes)
        XCTAssertEqual(storage.problem, .unavailable)
    }

    func testBrokenSymlinkDoesNotUseSystemDisk() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let symlink = directory.appendingPathComponent("disconnected")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: directory.appendingPathComponent("missing"))
        let storage = BuildStorage(symlink.appendingPathComponent("output"), role: "Output")
        XCTAssertNil(storage.availableBytes)
        XCTAssertEqual(storage.problem, .unavailable)
    }
}
