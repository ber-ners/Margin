//
//  GeocodeServiceProvider.swift
//  Calendr
//
//  Created by Paker on 07/09/2024.
//

import CoreLocation
import MapKit

struct Coordinates: Hashable {
    let latitude: CLLocationDegrees
    let longitude: CLLocationDegrees
}

extension Coordinates {

    init(_ coordinates: CLLocationCoordinate2D) {
        self.init(latitude: coordinates.latitude, longitude: coordinates.longitude)
    }
}

extension CLLocationCoordinate2D {

    init(_ coordinates: Coordinates) {
        self.init(latitude: coordinates.latitude, longitude: coordinates.longitude)
    }
}

protocol GeocodeServiceProviding {
    func geocodeLocation(_ location: String) async -> Coordinates?
}

class GeocodeServiceProvider<LocationCache: Cache>: GeocodeServiceProviding
where LocationCache.Key == String, LocationCache.Value == Coordinates? {

    private let cache: LocationCache

    init(cache: LocationCache = LRUCache(capacity: 50)) {
        self.cache = cache
    }

    func geocodeLocation(_ location: String) async -> Coordinates? {

        if let coordinates = cache.get(location) {
            #if DEBUG
            print("Cache hit for location: \"\(location)\"")
            #endif
            return coordinates
        }

        #if DEBUG
        print("Geocoding \"\(location)\"")
        #endif

        let sanitized = location.replacingOccurrences(of: ["(", ")"], with: " ")
        let geocoder = CLGeocoder()
        var geocoderLocation: CLLocationCoordinate2D?

        do {
            geocoderLocation = try await geocodeAddressString(geocoder, sanitized)
        } catch {
            #if DEBUG
            if !BuildConfig.isTesting {
                print(error.localizedDescription)
            }
            #endif
        }

        do {
            let searchLocation = try await naturalLanguageSearch(sanitized, in: geocoderLocation)

            guard let result = searchLocation ?? geocoderLocation else {
                cache.set(location, nil)
                return nil
            }

            let coordinates = Coordinates(result)
            cache.set(location, coordinates)
            return coordinates
        } catch {
            // Preserve a valid geocoder result even if local search fails, and do not
            // negative-cache transient network/rate-limit errors so retries can succeed.
            guard let geocoderLocation else {
                return nil
            }
            let coordinates = Coordinates(geocoderLocation)
            cache.set(location, coordinates)
            return coordinates
        }
    }

    private func geocodeAddressString(_ geocoder: CLGeocoder, _ address: String) async throws -> CLLocationCoordinate2D? {
        do {
            let placemarks = try await geocoder.geocodeAddressString(address)
            return placemarks.first?.location?.coordinate
        } catch {
            guard let error = error as? CLError, error.code == .geocodeFoundNoResult else {
                throw error
            }
            #if DEBUG
            print("Geocode found no result for \"\(address)\"")
            #endif
            return nil
        }
    }

    private func naturalLanguageSearch(_ location: String, in geocoderLocation: CLLocationCoordinate2D?) async throws -> CLLocationCoordinate2D? {
        let searchDistance: CLLocationDistance = 10000
        let searchRequest = MKLocalSearch.Request()
        searchRequest.naturalLanguageQuery = location

        if let geocoderLocation {
            searchRequest.region = MKCoordinateRegion(
                center: geocoderLocation,
                latitudinalMeters: searchDistance,
                longitudinalMeters: searchDistance
            )
        }
        do {
            let results = try await MKLocalSearch(request: searchRequest).start()
            return results.mapItems.first?.placemark.coordinate
        } catch {
            guard let error = error as? MKError, error.code == .placemarkNotFound else {
                throw error
            }
            #if DEBUG
            print("Placemark not found for \"\(location)\"")
            #endif
            return nil
        }
    }
}
