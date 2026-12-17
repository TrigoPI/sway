import Foundation
import SwayEngine

/// Open-Meteo's free APIs (no key): the weather now at a coordinate, and a
/// city's coordinate from its name. Completions run on the main thread.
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

    /// The weather now, and how warm it is.
    struct Forecast {
        var weather: Weather
        /// In degrees Celsius.
        var temperature: Double?
    }

    /// The weather now at `coordinate`. Only the coordinate rounded to two
    /// decimals (about a kilometre) is sent.
    static func forecast(at coordinate: SunClock.Coordinate,
                         completion: @escaping (Result<Forecast, Error>) -> Void) {
        let rounded = coarse(coordinate)
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.2f", rounded.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.2f", rounded.longitude)),
            URLQueryItem(name: "current", value: "weather_code,wind_speed_10m,cloud_cover,precipitation,temperature_2m"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        fetch(ForecastResponse.self, from: components) { result in
            completion(result.map { response in
                let now = response.current
                // The precipitation is what fell over the interval, in mm.
                let hours = Double(now.interval ?? 900) / 3600
                let rate = now.precipitation.map { $0 / max(hours, 1.0 / 60) }
                let weather = Weather(wmoCode: now.weather_code, windSpeed: now.wind_speed_10m ?? 0,
                                      cloudCover: now.cloud_cover ?? 0, precipitationRate: rate)
                return Forecast(weather: weather, temperature: now.temperature_2m)
            })
        }
    }

    /// `coordinate` to two decimals, about a kilometre: all a forecast needs.
    static func coarse(_ coordinate: SunClock.Coordinate) -> SunClock.Coordinate {
        SunClock.Coordinate(latitude: (coordinate.latitude * 100).rounded() / 100,
                            longitude: (coordinate.longitude * 100).rounded() / 100)
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            var interval: Int?
            var weather_code: Int
            var wind_speed_10m: Double?
            var cloud_cover: Double?
            var precipitation: Double?
            var temperature_2m: Double?
        }

        var current: Current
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
