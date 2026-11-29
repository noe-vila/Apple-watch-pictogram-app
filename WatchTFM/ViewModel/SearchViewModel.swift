//
//  SearchViewModel.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 24/5/23.
//

import Foundation
import SwiftUI

struct PictogramResult: Identifiable, Hashable {
    let id: Int
    let image: UIImage
    let imageURL: String
    let label: String?

    init(id: Int, image: UIImage, imageURL: String, label: String? = nil) {
        self.id = id
        self.image = image
        self.imageURL = imageURL
        self.label = label
    }
}

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var searchText = ""
    @Published private(set) var searchResults: [PictogramResult] = []
    @Published private(set) var isSearching = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasSearched = false
    private(set) var currentSearch: Task<Void, Never>?

    private let service: PictogramServiceProtocol
    private var searchGeneration = 0

    init(service: PictogramServiceProtocol = ArasaacPictogramService()) {
        self.service = service
    }

    func search() {
        currentSearch?.cancel()
        let text = searchText
        currentSearch = Task {
            await self.performSearch(for: text)
        }
    }

    func performSearch(for text: String) async {
        searchGeneration += 1
        let generation = searchGeneration

        guard service.searchURL(for: text) != nil else {
            searchResults = []
            hasSearched = false
            errorMessage = nil
            isSearching = false
            return
        }

        isSearching = true
        errorMessage = nil

        do {
            let results = try await service.search(text)
            guard !Task.isCancelled, generation == searchGeneration else { return }
            searchResults = results
            hasSearched = true
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, generation == searchGeneration else { return }
            searchResults = []
            hasSearched = true
            errorMessage = "No se pudieron cargar los pictogramas. Comprueba tu conexión."
        }

        isSearching = false
    }
}
