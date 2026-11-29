//
//  SearchViewModel.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 24/5/23.
//

import Foundation
import SwiftUI

struct PictogramResult: Hashable {
    let id: Int
    let image: UIImage
    let imageURL: String
}

class SearchViewModel: ObservableObject {
    @Published var searchText = ""
    @Published var searchResults: [PictogramResult] = []
    @Published var isSearching = false
    private let service: PictogramServiceProtocol

    init(service: PictogramServiceProtocol = ArasaacPictogramService()) {
        self.service = service
    }

    func performSearch() {
        guard let url = service.searchURL(for: searchText) else {
            return
        }

        isSearching = true

        service.fetchPictograms(at: url) { results in
            self.isSearching = false
            if let results = results {
                self.searchResults = results
            }
        }
    }
}
