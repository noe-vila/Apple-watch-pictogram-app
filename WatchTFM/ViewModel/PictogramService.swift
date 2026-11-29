//
//  PictogramService.swift
//  WatchTFM
//

import Foundation
import UIKit

protocol PictogramServiceProtocol {
    func searchURL(for text: String) -> URL?
    /// `completion` se llama siempre en la cola principal; `nil` indica fallo.
    func fetchPictograms(at url: URL, completion: @escaping ([PictogramResult]?) -> Void)
}

final class ArasaacPictogramService: PictogramServiceProtocol {
    private struct Pictogram: Codable {
        let _id: Int
    }

    private let session: URLSession
    private let loadImageData: (URL) -> Data?

    init(session: URLSession = .shared,
         loadImageData: @escaping (URL) -> Data? = { try? Data(contentsOf: $0) }) {
        self.session = session
        self.loadImageData = loadImageData
    }

    func searchURL(for text: String) -> URL? {
        guard let encodedText = text.lowercased().addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.arasaac.org/api/pictograms/es/search/\(encodedText)") else {
            return nil
        }
        return url
    }

    func fetchPictograms(at url: URL, completion: @escaping ([PictogramResult]?) -> Void) {
        let dataTask = session.dataTask(with: url) { data, response, error in
            guard let data = data else {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }

            do {
                let searchResults = try JSONDecoder().decode([Pictogram].self, from: data)

                DispatchQueue.global().async {
                    let pictogramResults = searchResults.compactMap { (pictogram: Pictogram) -> PictogramResult? in
                        guard let imageUrlString = self.getImageURLString(for: pictogram),
                              let url = URL(string: imageUrlString),
                              let data = self.loadImageData(url),
                              let image = UIImage(data: data) else {
                            return nil
                        }

                        let pictogramResult = PictogramResult(id: pictogram._id, image: image, imageURL: imageUrlString)
                        return pictogramResult
                    }

                    DispatchQueue.main.async {
                        completion(pictogramResults)
                    }
                }
            } catch {
                print("Error: \(error)")
                DispatchQueue.main.async {
                    completion(nil)
                }
            }
        }

        dataTask.resume()
    }

    private func getImageURLString(for pictogram: Pictogram) -> String? {
        return "https://api.arasaac.org/api/pictograms/\(pictogram._id)?download=false"
    }
}
