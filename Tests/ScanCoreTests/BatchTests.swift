import XCTest
@testable import ScanCore

final class BatchTests: XCTestCase {
    func makeBatch(_ n: Int) -> Batch {
        let b = Batch(); for i in 0..<n { b.append(TestImages.page(i)) }; return b
    }
    func ids(_ b: Batch) -> [Int] { b.pages.map { $0.raw.width - 10 } }

    func testAppendAndUndo() {
        let b = makeBatch(2)
        XCTAssertEqual(ids(b), [0, 1])
        b.undo(); XCTAssertEqual(ids(b), [0])
    }

    func testRotateWrapsAndUndoes() {
        let b = makeBatch(1); let id = b.pages[0].id
        b.rotate([id], by: 90); b.rotate([id], by: 90); b.rotate([id], by: 90); b.rotate([id], by: 90)
        XCTAssertEqual(b.pages[0].rotation, 0)
        b.rotate([id], by: -90); XCTAssertEqual(b.pages[0].rotation, 270)
        b.undo(); XCTAssertEqual(b.pages[0].rotation, 0)
    }

    func testSelectModes() {
        let b = makeBatch(5); let p = b.pages.map(\.id)
        b.select(p[1], mode: .single); XCTAssertEqual(b.selection, [p[1]])
        b.select(p[3], mode: .toggle); XCTAssertEqual(b.selection, [p[1], p[3]])
        b.select(p[4], mode: .range); XCTAssertEqual(b.selection, [p[3], p[4]])
        b.select(p[4], mode: .single); XCTAssertEqual(b.selection, [p[4]])
        b.select(p[4], mode: .single); XCTAssertTrue(b.selection.isEmpty)
        b.selectAll(); XCTAssertEqual(b.selection.count, 5)
        b.selectAll(); XCTAssertTrue(b.selection.isEmpty)
    }

    func testDeleteSelectionAndUndo() {
        let b = makeBatch(4); let p = b.pages.map(\.id)
        b.select(p[0], mode: .single); b.select(p[2], mode: .toggle)
        b.delete()
        XCTAssertEqual(ids(b), [1, 3]); XCTAssertTrue(b.selection.isEmpty)
        b.undo(); XCTAssertEqual(ids(b), [0, 1, 2, 3])
    }

    func testMoveLaterAndEarlier() {
        let b = makeBatch(4); let p = b.pages.map(\.id)
        b.move([p[1]], by: 1); XCTAssertEqual(ids(b), [0, 2, 1, 3])
        b.move([p[1]], by: -1); XCTAssertEqual(ids(b), [0, 1, 2, 3])
        b.move([p[0]], by: -1); XCTAssertEqual(ids(b), [0, 1, 2, 3])   // blocked at the start
    }

    func testMoveGroupKeepsRelativeOrder() {
        let b = makeBatch(5); let p = b.pages.map(\.id)
        b.move([p[1], p[2]], by: 1); XCTAssertEqual(ids(b), [0, 3, 1, 2, 4])
        b.move([p[3], p[4]], by: 1); XCTAssertEqual(ids(b), [0, 1, 3, 2, 4])   // last page stays blocked, other moves
    }

    func testDuplicateInsertsCopyAfterOriginal() {
        let b = makeBatch(3); let p = b.pages.map(\.id)
        b.duplicate([p[1]])
        XCTAssertEqual(ids(b), [0, 1, 1, 2])
        XCTAssertNotEqual(b.pages[1].id, b.pages[2].id)
    }

    func testDropGroupBeforeTarget() {
        let b = makeBatch(5); let p = b.pages.map(\.id)
        b.drop([p[3], p[4]], before: p[1])
        XCTAssertEqual(ids(b), [0, 3, 4, 1, 2])
        b.drop([p[0]], before: nil)
        XCTAssertEqual(ids(b), [3, 4, 1, 2, 0])
    }

    func testDropOntoSelfIsNoOp() {
        let b = makeBatch(3); let p = b.pages.map(\.id)
        b.drop([p[1]], before: p[1])
        XCTAssertEqual(ids(b), [0, 1, 2]); XCTAssertFalse(b.pages.isEmpty)
    }

    func testReplaceResetsRotation() {
        let b = makeBatch(1); let id = b.pages[0].id
        b.rotate([id], by: 90)
        b.select(id, mode: .single)
        let new = b.replace(id: id, with: TestImages.solid(50, 10))
        XCTAssertEqual(b.pages[0].raw.width, 50); XCTAssertEqual(b.pages[0].rotation, 0)
        XCTAssertEqual(b.pages[0].id, new); XCTAssertNotEqual(new, id)
        XCTAssertEqual(b.selection, [new])
    }

    func testOnChangeFires() {
        let b = Batch(); var n = 0
        b.onChange = { n += 1 }
        b.append(TestImages.page()); b.rotate([b.pages[0].id], by: 90)
        XCTAssertEqual(n, 2)
    }
}
