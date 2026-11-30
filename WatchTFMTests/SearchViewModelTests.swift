import XCTest
import UIKit
@testable import WatchTFM

@MainActor
final class SearchViewModelTests: XCTestCase {

    func testInitialState() {
        let vm = SearchViewModel()
        XCTAssertEqual(vm.searchText, "")
        XCTAssertTrue(vm.searchResults.isEmpty)
        XCTAssertFalse(vm.isSearching)
        XCTAssertNil(vm.errorMessage)
        XCTAssertFalse(vm.hasSearched)
        XCTAssertNil(vm.currentSearch)
    }

    func testPictogramResultIdentifiableAndHashableUsesAllFields() {
        let image = UIImage(systemName: "star")!
        let a = PictogramResult(id: 1, image: image, imageURL: "u")
        let b = PictogramResult(id: 1, image: image, imageURL: "u", label: nil)
        let c = PictogramResult(id: 2, image: image, imageURL: "u")
        let d = PictogramResult(id: 1, image: image, imageURL: "u", label: "estrella")
        XCTAssertEqual(a.id, 1)
        XCTAssertNil(a.label)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertNotEqual(a, d)
        XCTAssertEqual(Set([a, b, c, d]).count, 3)
    }
}
