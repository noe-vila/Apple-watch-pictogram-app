import Foundation
@testable import WatchTFM

/// `PictogramServiceProtocol` falso: `searchURL` devuelve `urlToReturn` y `fetchPictograms`
/// guarda la completion para que el test la dispare.
final class MockPictogramService: PictogramServiceProtocol {
    var urlToReturn: URL? = URL(string: "https://example.test/search/pan")
    private(set) var searchURLTexts: [String] = []
    private(set) var fetchCalls: [(url: URL, completion: ([PictogramResult]?) -> Void)] = []

    func searchURL(for text: String) -> URL? {
        searchURLTexts.append(text)
        return urlToReturn
    }

    func fetchPictograms(at url: URL, completion: @escaping ([PictogramResult]?) -> Void) {
        fetchCalls.append((url, completion))
    }
}
