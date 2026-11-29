import XCTest
import UIKit
@testable import WatchTFM

/// `SearchViewModel.performSearch` usa `URLSession.shared` directamente contra ARASAAC,
/// así que sin inyección de dependencias solo se puede testear el estado inicial y el modelo.
final class SearchViewModelTests: XCTestCase {

    func testInitialState() {
        let vm = SearchViewModel()
        XCTAssertEqual(vm.searchText, "")
        XCTAssertTrue(vm.searchResults.isEmpty)
        XCTAssertFalse(vm.isSearching)
    }

    func testPictogramResultHashableUsesAllFields() {
        let image = UIImage(systemName: "star")!
        let a = PictogramResult(id: 1, image: image, imageURL: "u")
        let b = PictogramResult(id: 1, image: image, imageURL: "u")
        let c = PictogramResult(id: 2, image: image, imageURL: "u")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(Set([a, b, c]).count, 2)
    }
}
