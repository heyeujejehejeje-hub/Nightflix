import Foundation

/// Lightweight Supabase REST transport. Authenticated requests must pass the
/// current user's access token; never use a service_role/secret key in the app.
actor MARLONBackend {
    static let shared = MARLONBackend()

    enum BackendError: Error {
        case invalidResponse
        case httpError(status: Int, message: String)
    }

    private let session: URLSession
    private let baseURL = MARLONSupabaseConfig.projectURL

    init(session: URLSession = .shared) {
        self.session = session
    }

    func request(
        path: String,
        method: String = "GET",
        accessToken: String? = nil,
        body: Data? = nil
    ) async throws -> Data {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw BackendError.invalidResponse
        }

        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let rawPath = String(parts[0])
        let normalizedPath = rawPath.hasPrefix("/") ? String(rawPath.dropFirst()) : rawPath
        components.path = "/\(normalizedPath)"
        if parts.count == 2 {
            components.percentEncodedQuery = String(parts[1])
        }
        guard let url = components.url else { throw BackendError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(MARLONSupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Bearer \(accessToken ?? MARLONSupabaseConfig.publishableKey)",
            forHTTPHeaderField: "Authorization"
        )
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Supabase request failed"
            throw BackendError.httpError(status: http.statusCode, message: message)
        }
        return data
    }
}
