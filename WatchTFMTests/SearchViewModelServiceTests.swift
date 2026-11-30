import XCTest
import UIKit
@testable import WatchTFM

@MainActor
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

    private func result(_ id: Int, label: String? = nil) -> PictogramResult {
        PictogramResult(id: id, image: UIImage(), imageURL: "https://example.test/\(id)", label: label)
    }

    func testEmptyTextDoesNothing() async {
        service.urlToReturn = nil
        let vm = SearchViewModel(service: service)
        vm.searchText = "   "
        await vm.performSearch(for: vm.searchText)

        XCTAssertEqual(service.searchURLTexts, ["   "])
        XCTAssertTrue(service.searchTexts.isEmpty)
        XCTAssertFalse(vm.isSearching)
        XCTAssertFalse(vm.hasSearched)
        XCTAssertTrue(vm.searchResults.isEmpty)
        XCTAssertNil(vm.errorMessage)
    }

    func testSearchSuccessUpdatesResultsAndState() async {
        let vm = SearchViewModel(service: service)
        service.suspendSearches = true
        vm.searchText = "Pan Tostado"
        vm.search()

        await TestHelpers.waitUntil("búsqueda en curso") { self.service.pendingSearchCount == 1 }
        XCTAssertTrue(vm.isSearching)
        XCTAssertNil(vm.errorMessage)

        service.resumeNextSearch(with: .success([result(3, label: "pan"), result(1, label: "tostada")]))
        await vm.currentSearch?.value

        XCTAssertEqual(service.searchURLTexts, ["Pan Tostado"])
        XCTAssertEqual(service.searchTexts, ["Pan Tostado"])
        XCTAssertFalse(vm.isSearching)
        XCTAssertTrue(vm.hasSearched)
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.searchResults.map(\.id), [3, 1])
        XCTAssertEqual(vm.searchResults.map(\.label), ["pan", "tostada"])
    }

    func testErrorClearsPreviousResultsAndSetsErrorMessage() async {
        let vm = SearchViewModel(service: service)
        service.searchResult = .success([result(1)])
        await vm.performSearch(for: "pan")
        XCTAssertEqual(vm.searchResults.map(\.id), [1])

        service.searchResult = .failure(PictogramServiceError.http(statusCode: 500))
        await vm.performSearch(for: "leche")

        XCTAssertFalse(vm.isSearching)
        XCTAssertTrue(vm.hasSearched)
        XCTAssertTrue(vm.searchResults.isEmpty)
        XCTAssertEqual(vm.errorMessage, "No se pudieron cargar los pictogramas. Comprueba tu conexión.")
    }

    func testNoResultsSetsHasSearchedAndClearsPreviousResults() async {
        let vm = SearchViewModel(service: service)
        service.searchResult = .success([result(1)])
        await vm.performSearch(for: "pan")
        XCTAssertEqual(vm.searchResults.map(\.id), [1])

        service.searchResult = .success([])
        await vm.performSearch(for: "inexistente")

        XCTAssertFalse(vm.isSearching)
        XCTAssertTrue(vm.hasSearched)
        XCTAssertTrue(vm.searchResults.isEmpty)
        XCTAssertNil(vm.errorMessage)
    }

    func testSecondSearchCancelsFirstAndLateFirstResultNeverShows() async {
        let vm = SearchViewModel(service: service)
        service.suspendSearches = true

        vm.searchText = "uno"
        vm.search()
        let firstTask = vm.currentSearch
        await TestHelpers.waitUntil("primera búsqueda suspendida") { self.service.pendingSearchCount == 1 }
        XCTAssertTrue(vm.isSearching)

        vm.searchText = "dos"
        vm.search()
        let secondTask = vm.currentSearch
        await TestHelpers.waitUntil("segunda búsqueda suspendida") { self.service.pendingSearchCount == 2 }
        XCTAssertEqual(firstTask?.isCancelled, true)
        XCTAssertEqual(secondTask?.isCancelled, false)
        XCTAssertTrue(vm.isSearching)

        // Termina la segunda búsqueda primero con éxito.
        service.resumeLatestSearch(with: .success([result(2, label: "dos")]))
        await secondTask?.value

        XCTAssertEqual(vm.searchResults.map(\.id), [2])
        XCTAssertTrue(vm.hasSearched)
        XCTAssertFalse(vm.isSearching)
        XCTAssertNil(vm.errorMessage)

        // La primera búsqueda termina tarde (incluso devolviendo un resultado): se ignora.
        service.resumeNextSearch(with: .success([result(1, label: "uno")]))
        await firstTask?.value

        XCTAssertEqual(service.wasCancelledWhenResumed, [false, true])
        XCTAssertEqual(vm.searchResults.map(\.id), [2])
        XCTAssertFalse(vm.isSearching)
        XCTAssertNil(vm.errorMessage)
    }

    func testCancelledFirstSearchDoesNotTurnOffIsSearchingForSecond() async {
        let vm = SearchViewModel(service: service)
        service.suspendSearches = true

        vm.searchText = "uno"
        vm.search()
        let firstTask = vm.currentSearch
        await TestHelpers.waitUntil("primera búsqueda suspendida") { self.service.pendingSearchCount == 1 }

        vm.searchText = "dos"
        vm.search()
        let secondTask = vm.currentSearch
        await TestHelpers.waitUntil("segunda búsqueda suspendida") { self.service.pendingSearchCount == 2 }

        // La primera búsqueda lanza CancellationError mientras la segunda sigue en curso.
        service.resumeNextSearch(with: .failure(CancellationError()))
        await firstTask?.value

        XCTAssertTrue(vm.isSearching, "Una búsqueda cancelada no puede apagar isSearching de la búsqueda activa")

        service.resumeNextSearch(with: .success([result(2)]))
        await secondTask?.value

        XCTAssertFalse(vm.isSearching)
        XCTAssertEqual(vm.searchResults.map(\.id), [2])
    }

    func testSearchAssignsItsGenerationWhenLaunchedNotWhenItStarts() {
        let vm = SearchViewModel(service: service)
        vm.searchText = "pan"
        XCTAssertEqual(vm.searchGeneration, 0)
        vm.search()
        XCTAssertEqual(vm.searchGeneration, 1, "Asignada de forma síncrona en search()")
        vm.search()
        XCTAssertEqual(vm.searchGeneration, 2)
    }

    func testStaleSearchStartingAfterANewerEmptySearchDoesNotLeaveIsSearchingStuck() async {
        // Reproducción determinista: la búsqueda "pan" se lanzó (generación 1) pero su Task
        // empieza a ejecutarse después de que una búsqueda vacía más reciente ya terminó.
        let vm = SearchViewModel(service: service)
        vm.searchText = "pan"
        vm.search()
        let staleTask = vm.currentSearch
        let staleGeneration = vm.searchGeneration

        service.urlToReturn = nil
        await vm.performSearch(for: "")
        XCTAssertFalse(vm.isSearching)

        service.urlToReturn = URL(string: "https://example.test/search/pan")
        await vm.runSearch(for: "pan", generation: staleGeneration)
        XCTAssertFalse(vm.isSearching, "La búsqueda superada no vuelve a encender isSearching")
        XCTAssertTrue(service.searchTexts.isEmpty, "Ni siquiera llega al servicio")

        await staleTask?.value
        XCTAssertFalse(vm.isSearching)
        XCTAssertTrue(service.searchTexts.isEmpty)
        XCTAssertFalse(vm.hasSearched)
    }

    func testCancelledLatestSearchTurnsOffIsSearching() async {
        let vm = SearchViewModel(service: service)
        service.suspendSearches = true
        vm.searchText = "pan"
        vm.search()
        let task = vm.currentSearch
        await TestHelpers.waitUntil("búsqueda suspendida") { self.service.pendingSearchCount == 1 }
        XCTAssertTrue(vm.isSearching)
        task?.cancel()
        service.resumeNextSearch(with: .failure(CancellationError()))
        await task?.value
        XCTAssertFalse(vm.isSearching, "Sin búsqueda más reciente, isSearching se apaga")
    }
}

/// Tests de `ArasaacPictogramService` con `StubURLProtocol` (sin red).
final class ArasaacPictogramServiceTests: XCTestCase {

    private var service: ArasaacPictogramService!

    private static let png: Data = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        service = ArasaacPictogramService(session: StubURLProtocol.makeSession())
    }

    override func tearDown() {
        StubURLProtocol.reset()
        service = nil
        super.tearDown()
    }

    // MARK: - searchURL

    func testSearchURLTrimsLowercasesAndEncodes() {
        XCTAssertEqual(service.searchURL(for: "  Pan  ")?.absoluteString,
                       "https://api.arasaac.org/api/pictograms/es/search/pan")
        XCTAssertEqual(service.searchURL(for: "Café con Leche")?.absoluteString,
                       "https://api.arasaac.org/api/pictograms/es/search/caf%C3%A9%20con%20leche")
        XCTAssertNil(service.searchURL(for: "   \n\t  "))
        XCTAssertNil(service.searchURL(for: ""))
    }

    func testSearchURLEscapesSlashAndQuestionMark() {
        let slash = service.searchURL(for: "pan/tostada")
        XCTAssertEqual(slash?.absoluteString, "https://api.arasaac.org/api/pictograms/es/search/pan%2Ftostada")

        let question = service.searchURL(for: "¿qué?")
        XCTAssertNotNil(question)
        XCTAssertFalse(question!.absoluteString.contains("?"))
        XCTAssertNil(question?.query)
    }

    // MARK: - search

    func testSearchDecodesLabelsAndPreservesOrderWithConcurrentDownloadsAndSkippedFailures() async throws {
        let searchURL = URL(string: "https://api.arasaac.org/api/pictograms/es/search/pan")!
        let lock = NSLock()
        var completedImageIDs: [String] = []

        StubURLProtocol.handler = { request in
            let urlString = request.url?.absoluteString ?? ""
            if urlString == searchURL.absoluteString {
                return .json(#"""
                [
                    {"_id": 3, "keywords": [{"keyword": "pan"}, {"keyword": "hogaza"}]},
                    {"_id": 2, "keywords": [{"keyword": "fallo404"}]},
                    {"_id": 1, "keywords": [{"keyword": "tostada"}]},
                    {"_id": 4, "keywords": [{"keyword": "corrupto"}]},
                    {"_id": 5}
                ]
                """#)
            }
            if urlString == "https://api.arasaac.org/api/pictograms/3?download=false" {
                return StubURLProtocol.Response(statusCode: 200, data: Self.png)
            }
            if urlString == "https://api.arasaac.org/api/pictograms/2?download=false" {
                return StubURLProtocol.Response(statusCode: 404, data: Data())
            }
            if urlString == "https://api.arasaac.org/api/pictograms/1?download=false" {
                return StubURLProtocol.Response(statusCode: 200, data: Self.png)
            }
            if urlString == "https://api.arasaac.org/api/pictograms/4?download=false" {
                return StubURLProtocol.Response(statusCode: 200, data: Data("no es imagen".utf8))
            }
            if urlString == "https://api.arasaac.org/api/pictograms/5?download=false" {
                return StubURLProtocol.Response(statusCode: 200, data: Self.png)
            }
            return .failure()
        }

        StubURLProtocol.onRequest = { recorded in
            if recorded.url.absoluteString == "https://api.arasaac.org/api/pictograms/3?download=false" {
                Thread.sleep(forTimeInterval: 0.08)
            }
            if recorded.url != searchURL {
                lock.withLock {
                    completedImageIDs.append(recorded.url.lastPathComponent)
                }
            }
        }

        let results = try await service.search("pan")

        XCTAssertEqual(results.map(\.id), [3, 1, 5], "Mantiene el orden original y omite 404/imagen inválida")
        XCTAssertEqual(results.map(\.label), ["pan", "tostada", nil])
        XCTAssertEqual(results.map(\.imageURL), [
            "https://api.arasaac.org/api/pictograms/3?download=false",
            "https://api.arasaac.org/api/pictograms/1?download=false",
            "https://api.arasaac.org/api/pictograms/5?download=false"
        ])
        XCTAssertEqual(completedImageIDs.count, 5)
    }

    func testSearch404ReturnsEmptyArray() async throws {
        StubURLProtocol.handler = { _ in .json(#"{"error":"not found"}"#, status: 404) }
        let results = try await service.search("nada")
        XCTAssertTrue(results.isEmpty)
    }

    func testSearchEmptyArrayReturnsEmptyResults() async throws {
        StubURLProtocol.handler = { _ in .json("[]") }
        let results = try await service.search("nada")
        XCTAssertTrue(results.isEmpty)
    }

    func testSearch500ThrowsHttpError() async {
        StubURLProtocol.handler = { _ in .json("error", status: 500) }
        do {
            _ = try await service.search("pan")
            XCTFail("Se esperaba PictogramServiceError.http(500)")
        } catch let error as PictogramServiceError {
            XCTAssertEqual(error, .http(statusCode: 500))
        } catch {
            XCTFail("Error inesperado: \(error)")
        }
    }

    func testSearchTransportErrorThrows() async {
        StubURLProtocol.handler = { _ in .failure() }
        do {
            _ = try await service.search("pan")
            XCTFail("Se esperaba error de transporte")
        } catch {
            XCTAssertNotNil(error as? URLError)
        }
    }
}
