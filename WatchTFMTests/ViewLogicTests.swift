import XCTest
import UIKit
@testable import WatchTFM

/// Lógica extraída de las vistas: índice del carrusel del reloj y color dominante de un pictograma.
final class ViewLogicTests: XCTestCase {

    // MARK: - SettingsView

    func testSaveNeedsTheCurrentPasswordAndSixCharacters() {
        XCTAssertEqual(SettingsView.minimumPasswordLength, 6, "Mínimo de Firebase")
        XCTAssertTrue(SettingsView.canSave(currentPassword: "actual", newPassword: "123456"))
        XCTAssertFalse(SettingsView.canSave(currentPassword: "actual", newPassword: "12345"))
        XCTAssertFalse(SettingsView.canSave(currentPassword: "", newPassword: "1234567"))
    }

    // MARK: - TaskListIndex

    func testIndexUsesCurrentTask() {
        let index = TaskListIndex.initial(current: 2, next: 3, count: 5)
        XCTAssertEqual(index.initial, 2)
        XCTAssertEqual(index.current, 2)
    }

    func testIndexFallsBackToNextTask() {
        let index = TaskListIndex.initial(current: nil, next: 1, count: 5)
        XCTAssertEqual(index.initial, 1)
        XCTAssertEqual(index.current, 1)
    }

    func testAllTasksPastSelectsLastButDimsAll() {
        let index = TaskListIndex.initial(current: nil, next: nil, count: 4)
        XCTAssertEqual(index.initial, 4, "todas las tareas quedan atenuadas")
        XCTAssertEqual(index.current, 3, "se selecciona la última")
    }

    func testNoTasksNeverNegative() {
        let index = TaskListIndex.initial(current: nil, next: nil, count: 0)
        XCTAssertEqual(index.initial, 0)
        XCTAssertEqual(index.current, 0)
    }

    func testSingleCurrentTask() {
        let index = TaskListIndex.initial(current: 0, next: nil, count: 1)
        XCTAssertEqual(index.initial, 0)
        XCTAssertEqual(index.current, 0)
    }

    // MARK: - UIImage.dominantColor

    private func image(color: UIColor, size: CGSize = CGSize(width: 8, height: 8)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testDominantColorOfTransparentImageIsNil() {
        XCTAssertNil(image(color: .clear).dominantColor)
    }

    func testDominantColorOfImageWithoutCGImageIsNil() {
        XCTAssertNil(UIImage().dominantColor)
    }

    func testDominantColorOfSolidRedIsRed() throws {
        let color = try XCTUnwrap(image(color: UIColor(red: 1, green: 0, blue: 0, alpha: 1)).dominantColor)
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(red, 1, accuracy: 0.02)
        XCTAssertEqual(green, 0, accuracy: 0.02)
        XCTAssertEqual(blue, 0, accuracy: 0.02)
        XCTAssertEqual(alpha, 1, accuracy: 0.001)
        XCTAssertFalse(red.isNaN)
    }
}
