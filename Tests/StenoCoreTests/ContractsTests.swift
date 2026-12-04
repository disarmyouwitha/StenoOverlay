import Foundation
import XCTest
@testable import StenoCore

final class ContractsTests: XCTestCase {
    func testBanksAndNumbers() throws {
        let left = try XCTUnwrap(Stroke("T"))
        let right = try XCTUnwrap(Stroke("-T"))
        XCTAssertEqual(left.mask, StenoPhysicalKey.leftT.bit)
        XCTAssertEqual(right.mask, StenoPhysicalKey.rightT.bit)
        XCTAssertEqual(Stroke("T-T")?.mask, left.mask | right.mask)
        XCTAssertEqual(Stroke("12-9"), Stroke("#ST-T"))
        XCTAssertEqual(Stroke("#ST-T")?.notation(useNumbers: true), "12-9")
        XCTAssertEqual(Stroke("STRET")?.notation(), "STRET")
        for bad in ["", "-", "--T", "TT", "TS", "t", "T-", "A-T", "1#"] {
            XCTAssertNil(Stroke(bad), bad)
        }
    }

    func testOutlineSerializationAndValidation() throws {
        let outline = try XCTUnwrap(Outline("T/-T"))
        XCTAssertEqual(outline.notation, "T/-T")
        XCTAssertEqual(try JSONDecoder().decode(Outline.self, from: JSONEncoder().encode(outline)), outline)
        XCTAssertThrowsError(try JSONDecoder().decode(Outline.self, from: Data("[]".utf8)))
        XCTAssertNil(Outline("T//-T"))
        let alternative = try XCTUnwrap(Outline("TEFT"))
        XCTAssertFalse(PracticeTarget(mode: .exactOutline, outlines: [outline]).accepts(outline: alternative, text: nil))
        XCTAssertTrue(PracticeTarget(mode: .alternativeOutlines, outlines: [outline, alternative])
            .accepts(outline: alternative, text: nil))
        XCTAssertTrue(PracticeTarget(mode: .translatedText, text: "a test", outlines: [outline])
            .accepts(outline: alternative, text: " A   TEST "))
        XCTAssertFalse(InputProvenance(origin: .translatedText, timing: .submissionOnly).exposesRawStroke)
    }
}
