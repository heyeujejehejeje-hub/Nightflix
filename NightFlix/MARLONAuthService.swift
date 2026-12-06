import Foundation
import Security

/// Supabase email/password authentication with Keychain-backed session persistence.
/// This service never uses a service_role key and never stores the user's password.
actor MARLONAuthService {
    static let shared = MARLONAuthService()

    struct Session: Codable, Sendable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: Int?
        let tokenType: String?
        let user: User
    }

    struct User: Codable, Sendable {
        let id: String
        let email: String?
    }

    enum AuthError: Error {
        case invalidResponse
        case invalidCredentials
        case confirmationRequired
        case keychain(status: OSStatus)
        case server(status: Int, message: String)
    }

    private struct AuthResponse: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Int?
        let token_type: String?
        let user: User?
        let msg: String?
        let message: String?
    }

    private let session: URLSession
    private let keychainAccount = "marlon.supabase.session"

    init(session: URLSession = .shared) {
        self.session = session
    }

    func currentSession() throws -> Session? {
        guard let data = try readKeychainData() else { return nil }
        return try JSONDecoder().decode(Session.self, from: data)
    }

    func signUp(email: String, password: String, displayName: String) async throws -> Session? {
        let payload: [String: Any] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password,
            "data": ["name": displayName]
        ]
        let response = try await send(path: "/auth/v1/signup", payload: payload)
        guard let access = response.access_token,
              let refresh = response.refresh_token,
              let user = response.user else {
            throw AuthError.confirmationRequired
        }
        let value = Session(
            accessToken: access,
            refreshToken: refresh,
            expiresIn: response.expires_in,
            tokenType: response.token_type,
            user: user
        )
        try save(value)
        return value
    }

    func signIn(email: String, password: String) async throws -> Session {
        let payload: [String: Any] = [
            "email": email.trimmingCharacters(in: .whitespacesAndNewlines),
            "password": password
        ]
        let response = try await send(
            path: "/auth/v1/token?grant_type=password",
            payload: payload
        )
        guard let access = response.access_token,
              let refresh = response.refresh_token,
              let user = response.user else {
            throw AuthError.invalidCredentials
        }
        let value = Session(
            accessToken: access,
            refreshToken: refresh,
            expiresIn: response.expires_in,
            tokenType: response.token_type,
            user: user
        )
        try save(value)
        return value
    }

    func refreshSession() async throws -> Session {
        guard let previous = try currentSession() else {
            throw AuthError.invalidCredentials
        }
        let response = try await send(
            path: "/auth/v1/token?grant_type=refresh_token",
            payload: ["refresh_token": previous.refreshToken]
        )
        guard let access = response.access_token,
              let refresh = response.refresh_token,
              let user = response.user else {
            try clearSession()
            throw AuthError.invalidCredentials
        }
        let value = Session(
            accessToken: access,
            refreshToken: refresh,
            expiresIn: response.expires_in,
            tokenType: response.token_type,
            user: user
        )
        try save(value)
        return value
    }

    func signOut() async throws {
        guard let value = try currentSession() else { return }
        var request = makeRequest(path: "/auth/v1/logout", method: "POST")
        request.setValue("Bearer \(value.accessToken)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AuthError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw AuthError.server(status: http.statusCode, message: "No se pudo cerrar la sesión.")
        }
        try clearSession()
    }

    func clearSession() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: MARLONSupabaseConfig.keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AuthError.keychain(status: status)
        }
    }

    private func send(path: String, payload: [String: Any]) async throws -> AuthResponse {
        var request = makeRequest(path: path, method: "POST")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AuthError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let decoded = try? JSONDecoder().decode(AuthResponse.self, from: data)
            let message = decoded?.message ?? decoded?.msg ?? "Error de autenticación."
            throw AuthError.server(status: http.statusCode, message: message)
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    private func makeRequest(path: String, method: String) -> URLRequest {
        var components = URLComponents(
            url: MARLONSupabaseConfig.projectURL,
            resolvingAgainstBaseURL: false
        )!
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        components.path = String(parts[0])
        if parts.count == 2 {
            components.percentEncodedQuery = String(parts[1])
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(MARLONSupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(MARLONSupabaseConfig.publishableKey)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func save(_ value: Session) throws {
        let data = try JSONEncoder().encode(value)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: MARLONSupabaseConfig.keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let updateStatus = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var insert = base
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(insert as CFDictionary, nil)
            guard status == errSecSuccess else { throw AuthError.keychain(status: status) }
        } else if updateStatus != errSecSuccess {
            throw AuthError.keychain(status: updateStatus)
        }
    }

    private func readKeychainData() throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: MARLONSupabaseConfig.keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw AuthError.keychain(status: status)
        }
        return data
    }
}
