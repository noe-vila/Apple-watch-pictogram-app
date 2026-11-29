import XCTest
import UIKit
@testable import WatchTFM

/// Caracterización de `SearchViewModel` con `MockPictogramService`.
final class SearchViewModelServiceTests: XCTestCase {

    private var service: MockPictogramService!

    override func setUp() {
        super.setUp()
        service = MockPictogramService()
    }

    override func tearDown() {
        service = nil
        super.tearDown()
    }

    private func result(_ id: Int) -> PictogramResult {
        PictogramResult(id: id, image: UIImage(), imageURL: "https://example.test/\(id)")
    }

    func testPerformSearchWithoutURLDoesNothing() {
        service.urlToReturn = nil
        let vm = SearchViewModel(service: service)
        vm.searchText = "pan"
        vm.performSearch()
        XCTAssertEqual(service.searchURLTexts, ["pan"])
        XCTAssertTrue(service.fetchCalls.isEmpty)
        XCTAssertFalse(vm.isSearching)
    }

    func testPerformSearchPassesTextAndURLAndSetsSearching() {
        let vm = SearchViewModel(service: service)
        vm.searchText = "Pan Tostado"
        vm.performSearch()
        XCTAssertEqual(service.searchURLTexts, ["Pan Tostado"], "El view model no transforma el texto")
        XCTAssertEqual(service.fetchCalls.map(\.url), [service.urlToReturn!])
        XCTAssertTrue(vm.isSearching)
    }

    func testResultsReplacePreviousInOrder() {
        let vm = SearchViewModel(service: service)
        vm.performSearch()
        service.fetchCalls[0].completion([result(3), result(1)])
        XCTAssertFalse(vm.isSearching)
        XCTAssertEqual(vm.searchResults.map(\.id), [3, 1])

        vm.performSearch()
        service.fetchCalls[1].completion([result(7)])
        XCTAssertEqual(vm.searchResults.map(\.id), [7])
    }

    func testFailureClearsSearchingAndKeepsPreviousResults() {
        let vm = SearchViewModel(service: service)
        vm.performSearch()
        service.fetchCalls[0].completion([result(1)])
        vm.performSearch()
        XCTAssertTrue(vm.isSearching)
        service.fetchCalls[1].completion(nil)
        XCTAssertFalse(vm.isSearching)
        XCTAssertEqual(vm.searchResults.map(\.id), [1])
    }

    func testEmptyResultsClearList() {
        let vm = SearchViewModel(service: service)
        vm.performSearch()
        service.fetchCalls[0].completion([result(1)])
        vm.performSearch()
        service.fetchCalls[1].completion([])
        XCTAssertTrue(vm.searchResults.isEmpty)
    }
}

/// Caracterización de `ArasaacPictogramService` con `StubURLProtocol` y descarga de
/// imágenes inyectada (sin red).
final class ArasaacPictogramServiceTests: XCTestCase {

    private var loadedURLs: [URL] = []
    private var loadedOnMain: [Bool] = []
    private var imagesByID: [Int: Data] = [:]
    private var service: ArasaacPictogramService!

    private static let png: Data = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        loadedURLs = []
        loadedOnMain = []
        imagesByID = [:]
        service = ArasaacPictogramService(session: StubURLProtocol.makeSession()) { [unowned self] url in
            self.loadedURLs.append(url)
            self.loadedOnMain.append(Thread.isMainThread)
            let id = Int(url.lastPathComponent) ?? -1
            return self.imagesByID[id]
        }
    }

    override func tearDown() {
        StubURLProtocol.reset()
        service = nil
        super.tearDown()
    }

    private func fetch(_ url: URL = URL(string: "https://api.arasaac.org/api/pictograms/es/search/pan")!) -> (results: [PictogramResult]?, onMain: Bool) {
        let done = expectation(description: "fetchPictograms")
        var output: ([PictogramResult]?, Bool)?
        service.fetchPictograms(at: url) { results in
            output = (results, Thread.isMainThread)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return output!
    }

    // MARK: - searchURL

    func testSearchURLLowercasesAndEncodes() {
        XCTAssertEqual(service.searchURL(for: "Pan")?.absoluteString,
                       "https://api.arasaac.org/api/pictograms/es/search/pan")
        XCTAssertEqual(service.searchURL(for: "Café con Leche")?.absoluteString,
                       "https://api.arasaac.org/api/pictograms/es/search/caf%C3%A9%20con%20leche")
    }

    func testSearchURLKnownBug16SlashAndQuestionMarkNotEscaped() {
        // REFACTOR_PLAN Bug 16: .urlQueryAllowed en un segmento de path.
        let slash = service.searchURL(for: "pan/tostada")
        XCTAssertEqual(slash?.absoluteString, "https://api.arasaac.org/api/pictograms/es/search/pan/tostada")
        XCTAssertEqual(slash?.pathComponents.suffix(2), ["pan", "tostada"])

        let question = service.searchURL(for: "¿qué?")
        XCTAssertEqual(question?.absoluteString, "https://api.arasaac.org/api/pictograms/es/search/%C2%BFqu%C3%A9?")
        XCTAssertEqual(question?.lastPathComponent, "¿qué", "El ? final se interpreta como query")
    }

    // MARK: - fetchPictograms

    func testFetchRequestsGivenURLAndKeepsOrderSkippingMissingImages() throws {
        imagesByID = [1: Self.png, 3: Self.png, 4: Data("no es imagen".utf8)]
        StubURLProtocol.handler = { _ in .json(#"[{"_id":3},{"_id":2},{"_id":1},{"_id":4}]"#) }
        let url = URL(string: "https://api.arasaac.org/api/pictograms/es/search/pan")!

        let output = fetch(url)

        XCTAssertTrue(output.onMain)
        XCTAssertEqual(StubURLProtocol.recordedRequests.map(\.url), [url])
        XCTAssertEqual(StubURLProtocol.recordedRequests.first?.method, "GET")
        let results = try XCTUnwrap(output.results)
        XCTAssertEqual(results.map(\.id), [3, 1], "Sin imagen (2) o imagen inválida (4) → se omite")
        XCTAssertEqual(results.map(\.imageURL), ["https://api.arasaac.org/api/pictograms/3?download=false",
                                                 "https://api.arasaac.org/api/pictograms/1?download=false"])
        XCTAssertEqual(loadedURLs.map(\.absoluteString), [3, 2, 1, 4].map { "https://api.arasaac.org/api/pictograms/\($0)?download=false" },
                       "Descarga secuencial en el orden de la respuesta")
        XCTAssertEqual(loadedOnMain, [false, false, false, false])
    }

    func testFetchEmptyArrayGivesEmptyResults() {
        StubURLProtocol.handler = { _ in .json("[]") }
        let output = fetch()
        XCTAssertEqual(output.results?.count, 0)
        XCTAssertTrue(output.onMain)
    }

    func testFetchTransportErrorGivesNilOnMain() {
        StubURLProtocol.handler = { _ in .failure() }
        let output = fetch()
        XCTAssertNil(output.results)
        XCTAssertTrue(output.onMain)
        XCTAssertTrue(loadedURLs.isEmpty)
    }

    func testFetchBadJSONGivesNilOnMain() {
        StubURLProtocol.handler = { _ in .json(#"{"error":"not found"}"#, status: 404) }
        let output = fetch()
        XCTAssertNil(output.results)
        XCTAssertTrue(output.onMain)
        XCTAssertTrue(loadedURLs.isEmpty)
    }

    func testFetchAllImagesFailGivesEmptyResults() {
        StubURLProtocol.handler = { _ in .json(#"[{"_id":1},{"_id":2}]"#) }
        let output = fetch()
        XCTAssertEqual(output.results?.count, 0)
        XCTAssertEqual(loadedURLs.count, 2)
    }
}
