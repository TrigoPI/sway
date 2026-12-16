import Foundation

/// Open-Meteo's free APIs (no key): a city's coordinate from its name.
/// Completions run on the main thread.
enum OpenMeteo {
    /// A named place and where it is.
    struct Place: Equatable {
        var name: String
        var coordinate: SunClock.Coordinate
    }

    enum Failure: Error {
        /// The service answered, but knows no such place.
        case notFound
        case badResponse
    }

    /// The place best matching `name`, in the user's language.
    static func findPlace(named name: String, completion: @escaping (Result<Place, Error>) -> Void) {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "1"),
            URLQueryItem(name: "language", value: Locale.current.language.languageCode?.identifier ?? "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        fetch(GeocodingResponse.self, from: components) { result in
            completion(result.flatMap { response in
                guard let first = response.results?.first else { return .failure(Failure.notFound) }
                let name = [first.name, first.country].compactMap { $0 }.joined(separator: ", ")
                return .success(Place(name: name, coordinate: SunClock.Coordinate(
                    latitude: first.latitude, longitude: first.longitude)))
            })
        }
    }

    private struct GeocodingResponse: Decodable {
        struct Result: Decodable {
            var name: String
            var country: String?
            var latitude: Double
            var longitude: Double
        }

        var results: [Result]?
    }

    /// Decodes the JSON at `components`' URL, handing the result to the main thread.
    private static func fetch<Response: Decodable>(_ type: Response.Type, from components: URLComponents,
                                                   completion: @escaping (Result<Response, Error>) -> Void) {
        guard let url = components.url else {
            completion(.failure(Failure.badResponse))
            return
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let result: Result<Response, Error>
            if let error {
                result = .failure(error)
            } else if let data, let http = response as? HTTPURLResponse, http.statusCode == 200 {
                result = Result { try JSONDecoder().decode(Response.self, from: data) }
            } else {
                result = .failure(Failure.badResponse)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
}
