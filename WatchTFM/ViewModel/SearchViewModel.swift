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
    /// Se asigna al lanzar cada búsqueda (no al empezar a ejecutarse): solo la más reciente publica.
    private(set) var searchGeneration = 0

    init(service: PictogramServiceProtocol = ArasaacPictogramService()) {
        self.service = service
    }

    func search() {
        currentSearch?.cancel()
        let text = searchText
        let generation = nextGeneration()
        currentSearch = Task {
            await self.runSearch(for: text, generation: generation)
        }
    }

    func performSearch(for text: String) async {
        await runSearch(for: text, generation: nextGeneration())
    }

    private func nextGeneration() -> Int {
        searchGeneration += 1
        return searchGeneration
    }

    /// Una búsqueda ya superada (o cancelada) antes de empezar no toca el estado.
    func runSearch(for text: String, generation: Int) async {
        guard generation == searchGeneration, !Task.isCancelled else { return }
        defer {
            if generation == searchGeneration { isSearching = false }
        }

        guard service.searchURL(for: text) != nil else {
            searchResults = []
            hasSearched = false
            errorMessage = nil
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
    }
}
