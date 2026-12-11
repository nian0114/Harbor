import XCTest
@testable import HarborKit

final class FileDropConfigurationTests:XCTestCase {
    func testAllDefaultModesAndOptionActionsHaveUnambiguousBoundaries() {
        let zones = FileDropConfiguration()
        XCTAssertEqual(zones.action(relativeX:0.619,option:false),.upload)
        XCTAssertEqual(zones.action(relativeX:0.62,option:false),.filename)
        XCTAssertEqual(zones.action(relativeX:0.8,option:true),.localPath)
        XCTAssertEqual(zones.action(relativeX:0.2,option:true),.upload)
        for x in [0.1,0.9] {
            XCTAssertEqual(FileDropConfiguration(mode:.upload).action(relativeX:x,option:false),.upload)
            XCTAssertEqual(FileDropConfiguration(mode:.upload).action(relativeX:x,option:true),.filename)
            XCTAssertEqual(FileDropConfiguration(mode:.name).action(relativeX:x,option:false),.filename)
            XCTAssertEqual(FileDropConfiguration(mode:.name).action(relativeX:x,option:true),.upload)
        }
        XCTAssertEqual(FileDropConfiguration(setting:{ _ in "invalid" }),FileDropConfiguration())
        XCTAssertTrue(FileDropConfiguration(setting:{ $0 == "ssh_drop_insert_paths" ? "1" : "name" }).automaticPaths)
    }
}
