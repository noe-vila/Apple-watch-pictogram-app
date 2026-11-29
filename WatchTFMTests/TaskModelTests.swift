import XCTest
import UIKit
@testable import WatchTFM

final class TaskModelTests: XCTestCase {

    // MARK: - Init

    func testInitEncodesImageDataAsBase64() {
        let data = Data([0x01, 0x02, 0x03])
        let task = PictoTask(imageData: data)
        XCTAssertEqual(task.imageData, data.base64EncodedString())
    }

    func testInitEncodesAvgColorDataAsBase64() {
        let data = Data([0xAA, 0xBB])
        let task = PictoTask(avgColorData: data)
        XCTAssertEqual(task.avgColorData, data.base64EncodedString())
    }

    func testDefaults() {
        let task = PictoTask()
        XCTAssertEqual(task.imageData, "")
        XCTAssertEqual(task.avgColorData, "")
        XCTAssertEqual(task.name, "")
        XCTAssertFalse(task.taskTodayDone)
        XCTAssertNotNil(UUID(uuidString: task.id), "El id por defecto es un UUID")
    }

    func testDefaultIdsAreUnique() {
        XCTAssertNotEqual(PictoTask().id, PictoTask().id)
    }

    func testCustomValuesArePreserved() {
        let start = TestHelpers.timeOfDay(8, 0)
        let end = TestHelpers.timeOfDay(9, 30)
        let task = PictoTask(id: "abc", name: "Desayunar", startDate: start, endDate: end, taskTodayDone: true)
        XCTAssertEqual(task.id, "abc")
        XCTAssertEqual(task.name, "Desayunar")
        XCTAssertEqual(task.startDate, start)
        XCTAssertEqual(task.endDate, end)
        XCTAssertTrue(task.taskTodayDone)
    }

    // MARK: - Equatable / Hashable

    func testEqualityIncludesTaskTodayDone() {
        let a = PictoTask(id: "1", name: "X", startDate: Date(timeIntervalSince1970: 0), endDate: Date(timeIntervalSince1970: 60))
        var b = a
        XCTAssertEqual(a, b)
        b.taskTodayDone = true
        XCTAssertNotEqual(a, b, "Comportamiento actual: marcar como hecha cambia la igualdad")
    }

    func testSameDataDifferentIdAreNotEqual() {
        let start = Date(timeIntervalSince1970: 0)
        let a = PictoTask(id: "1", name: "X", startDate: start, endDate: start)
        let b = PictoTask(id: "2", name: "X", startDate: start, endDate: start)
        XCTAssertNotEqual(a, b)
    }

    func testHashableInSet() {
        let a = PictoTask(id: "1", name: "X", startDate: Date(timeIntervalSince1970: 0), endDate: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(Set([a, a]).count, 1)
    }

    // MARK: - Codable

    func testEncodeUsesAvgColorKeyAndOmitsTaskTodayDone() throws {
        let task = PictoTask(id: "1", imageData: Data([1]), name: "N", avgColorData: Data([2]), taskTodayDone: true)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(task)) as! [String: Any]
        XCTAssertEqual(Set(json.keys), ["id", "imageData", "name", "startDate", "endDate", "avgColor"])
        XCTAssertEqual(json["avgColor"] as? String, Data([2]).base64EncodedString())
        XCTAssertEqual(json["imageData"] as? String, Data([1]).base64EncodedString())
    }

    func testRoundTripPreservesFieldsButResetsTaskTodayDone() throws {
        let original = PictoTask(id: "1", imageData: Data([1, 2]), name: "N",
                            startDate: TestHelpers.timeOfDay(10, 0), endDate: TestHelpers.timeOfDay(11, 0),
                            avgColorData: Data([3]), taskTodayDone: true)
        let decoded = try JSONDecoder().decode(PictoTask.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.imageData, original.imageData, "No debe volver a codificar en base64")
        XCTAssertEqual(decoded.avgColorData, original.avgColorData)
        XCTAssertEqual(decoded.name, original.name)
        XCTAssertEqual(decoded.startDate, original.startDate)
        XCTAssertEqual(decoded.endDate, original.endDate)
        XCTAssertFalse(decoded.taskTodayDone, "Comportamiento actual: taskTodayDone no se persiste")
    }

    func testDecodeFailsWithAvgColorDataKey() {
        // El servidor (REST) usa "avgColorData", pero Codable espera "avgColor".
        let json = #"{"id":"1","imageData":"","name":"N","startDate":0,"endDate":0,"avgColorData":""}"#
        XCTAssertThrowsError(try JSONDecoder().decode(PictoTask.self, from: Data(json.utf8)))
    }

    func testDecodeFailsWhenFieldMissing() {
        let json = #"{"id":"1","imageData":"","startDate":0,"endDate":0,"avgColor":""}"#
        XCTAssertThrowsError(try JSONDecoder().decode(PictoTask.self, from: Data(json.utf8)))
    }

    // MARK: - UIColor <-> Data

    func testColorRoundTrip() throws {
        let color = UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.8)
        let data = color.encodeToData()
        XCTAssertFalse(data.isEmpty)
        let decoded = try XCTUnwrap(UIColor.decodeFromData(data))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        decoded.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertEqual(r, 0.2, accuracy: 0.001)
        XCTAssertEqual(g, 0.4, accuracy: 0.001)
        XCTAssertEqual(b, 0.6, accuracy: 0.001)
        XCTAssertEqual(a, 0.8, accuracy: 0.001)
    }

    func testColorRoundTripThroughTaskBase64() throws {
        let task = PictoTask(avgColorData: UIColor.red.encodeToData())
        let data = try XCTUnwrap(Data(base64Encoded: task.avgColorData))
        XCTAssertEqual(UIColor.decodeFromData(data), UIColor.red)
    }

    func testDecodeColorFromInvalidDataReturnsNil() {
        XCTAssertNil(UIColor.decodeFromData(Data([0x00, 0x01, 0x02])))
        XCTAssertNil(UIColor.decodeFromData(Data()))
    }
}
