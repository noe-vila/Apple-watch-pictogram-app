import Foundation
@testable import WatchTFM

/// `PictogramServiceProtocol` falso para tests de `SearchViewModel`.
final class MockPictogramService: PictogramServiceProtocol {
    var urlToReturn: URL? = URL(string: "https://example.test/search/pan")
    var searchResult: Result<[PictogramResult], Error> = .success([])
    var suspendSearches = false

    private(set) var searchURLTexts: [String] = []
    private(set) var searchTexts: [String] = []
    private(set) var wasCancelledWhenResumed: [Bool] = []

    private var searchWaiters: [CheckedContinuation<Result<[PictogramResult], Error>, Never>] = []

    var pendingSearchCount: Int { searchWaiters.count }

    func searchURL(for text: String) -> URL? {
        searchURLTexts.append(text)
        return urlToReturn
    }

    @MainActor
    func search(_ text: String) async throws -> [PictogramResult] {
        searchTexts.append(text)
        if suspendSearches {
            let result = await withCheckedContinuation { continuation in
                searchWaiters.append(continuation)
            }
            wasCancelledWhenResumed.append(Task.isCancelled)
            return try result.get()
        }
        wasCancelledWhenResumed.append(Task.isCancelled)
        return try searchResult.get()
    }

    @MainActor
    func resumeNextSearch(with result: Result<[PictogramResult], Error>) {
        guard !searchWaiters.isEmpty else { return }
        searchWaiters.removeFirst().resume(returning: result)
    }

    @MainActor
    func resumeLatestSearch(with result: Result<[PictogramResult], Error>) {
        guard !searchWaiters.isEmpty else { return }
        searchWaiters.removeLast().resume(returning: result)
    }

    @MainActor
    func resumeAllSearches(with result: Result<[PictogramResult], Error>? = nil) {
        let waiters = searchWaiters
        searchWaiters = []
        let resolved = result ?? searchResult
        waiters.forEach { $0.resume(returning: resolved) }
    }
}
