//
//  PictogramService.swift
//  WatchTFM
//

import Foundation
import UIKit

enum PictogramServiceError: Error, Equatable {
    case http(statusCode: Int)
    case invalidResponse
}

protocol PictogramServiceProtocol {
    func searchURL(for text: String) -> URL?
    func search(_ text: String) async throws -> [PictogramResult]
}

final class ArasaacPictogramService: PictogramServiceProtocol {
    private struct Pictogram: Decodable {
        let _id: Int
        let keywords: [Keyword]?

        struct Keyword: Decodable {
            let keyword: String
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func searchURL(for text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            return nil
        }

        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let encodedText = trimmed.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://api.arasaac.org/api/pictograms/es/search/\(encodedText)") else {
            return nil
        }
        return url
    }

    func search(_ text: String) async throws -> [PictogramResult] {
        guard let url = searchURL(for: text) else {
            return []
        }

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw PictogramServiceError.invalidResponse
        }

        if httpResponse.statusCode == 404 {
            return []
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw PictogramServiceError.http(statusCode: httpResponse.statusCode)
        }

        let pictograms = try JSONDecoder().decode([Pictogram].self, from: data)
        try Task.checkCancellation()

        var ordered = [PictogramResult?](repeating: nil, count: pictograms.count)

        await withTaskGroup(of: (Int, PictogramResult?).self) { group in
            for (index, pictogram) in pictograms.enumerated() {
                let id = pictogram._id
                let label = pictogram.keywords?.first?.keyword
                let imageURLString = "https://api.arasaac.org/api/pictograms/\(id)?download=false"

                group.addTask { [session] in
                    guard let imageURL = URL(string: imageURLString),
                          let (imageData, imageResponse) = try? await session.data(from: imageURL),
                          let imageHTTPResponse = imageResponse as? HTTPURLResponse,
                          (200..<300).contains(imageHTTPResponse.statusCode),
                          let image = UIImage(data: imageData) else {
                        return (index, nil)
                    }

                    let result = PictogramResult(id: id, image: image, imageURL: imageURLString, label: label)
                    return (index, result)
                }
            }

            for await (index, result) in group {
                ordered[index] = result
            }
        }

        try Task.checkCancellation()
        return ordered.compactMap { $0 }
    }
}
