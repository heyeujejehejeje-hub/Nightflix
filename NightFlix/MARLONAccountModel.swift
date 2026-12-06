import Foundation
import Observation

/// User-facing account state. All profile reads and writes use the user's own
/// Supabase access token and are constrained again by database RLS.
@MainActor
@Observable
final class MARLONAccountModel {
    struct Profile: Codable, Sendable {
        let user_id: String
        var username: String
        var avatar_url: String?
        let role: String
    }

    struct StreakSnapshot: Sendable {
        let currentDays: Int
        let longestDays: Int
        let coinBalance: Int64
    }

    private struct StreakRow: Decodable {
        let current_days: Int
        let longest_days: Int
    }

    private struct CoinEntry: Decodable {
        let amount: Int64
    }

    private struct ClaimPayload: Encodable {
        let p_timezone: String
    }

    private struct ClaimResponse: Decodable {
        let claimed: Bool
        let reason: String
        let current_days: Int
        let longest_days: Int
        let coin_balance: Int64
        let reward: Int64
        let penalty: Int64
    }

    enum AccountError: LocalizedError {
        case missingSession
        case invalidProfile
        case invalidName

        var errorDescription: String? {
            switch self {
            case .missingSession: return "Inicia sesión para continuar."
            case .invalidProfile: return "No pudimos cargar tu perfil."
            case .invalidName: return "Escribe un nombre de perfil válido."
            }
        }
    }

    private(set) var session: MARLONAuthService.Session?
    private(set) var profile: Profile?
    private(set) var streak: StreakSnapshot?
    private(set) var isLoading = false
    private(set) var message: String?

    var isSignedIn: Bool { session != nil }

    init() {
        Task { await restoreSession() }
    }

    func restoreSession() async {
        do {
            guard let saved = try await MARLONAuthService.shared.currentSession() else { return }
            session = saved
            do {
                try await loadProfile()
            } catch {
                // A stale access token is refreshed once before giving up.
                let refreshed = try await MARLONAuthService.shared.refreshSession()
                session = refreshed
                try await loadProfile()
            }
        } catch {
            session = nil
            profile = nil
            message = "Vuelve a iniciar sesión para sincronizar tu perfil."
        }
    }

    func signIn(email: String, password: String) async {
        await perform {
            let value = try await MARLONAuthService.shared.signIn(email: email, password: password)
            self.session = value
            try await self.loadProfile()
        }
    }

    func signUp(email: String, password: String, displayName: String) async {
        await perform {
            let value = try await MARLONAuthService.shared.signUp(
                email: email,
                password: password,
                displayName: displayName
            )
            self.session = value
            if value != nil {
                try await self.loadProfile()
            } else {
                self.message = "Revisa tu correo para confirmar la cuenta y después inicia sesión."
            }
        }
    }

    func signOut() async {
        await perform {
            try await MARLONAuthService.shared.signOut()
            self.session = nil
            self.profile = nil
            self.streak = nil
        }
    }

    func updateUsername(_ value: String) async {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...24).contains(name.count) else {
            message = AccountError.invalidName.localizedDescription
            return
        }
        await perform {
            guard let session = self.session else { throw AccountError.missingSession }
            let body = try JSONEncoder().encode(["username": name])
            let path = "rest/v1/marlon_profiles?user_id=eq.\(session.user.id)"
            _ = try await MARLONBackend.shared.request(
                path: path,
                method: "PATCH",
                accessToken: session.accessToken,
                body: body
            )
            try await self.loadProfile()
            self.message = "Nombre de perfil actualizado."
        }
    }

    func clearMessage() {
        message = nil
    }

    private func loadProfile() async throws {
        guard let session else { throw AccountError.missingSession }
        let path = "rest/v1/marlon_profiles?select=user_id,username,avatar_url,role&user_id=eq.\(session.user.id)"
        let data = try await MARLONBackend.shared.request(
            path: path,
            accessToken: session.accessToken
        )
        let profiles = try JSONDecoder().decode([Profile].self, from: data)
        guard let profile = profiles.first else { throw AccountError.invalidProfile }
        self.profile = profile
        await refreshStreak()
    }

    /// Reads the user's own streak and coin ledger. Postgres remains authoritative.
    func refreshStreak() async {
        guard let session else {
            streak = nil
            return
        }

        do {
            let streakPath = "rest/v1/marlon_user_streaks?select=current_days,longest_days&user_id=eq.\(session.user.id)"
            let ledgerPath = "rest/v1/marlon_coin_ledger?select=amount&user_id=eq.\(session.user.id)"
            async let streakData = MARLONBackend.shared.request(path: streakPath, accessToken: session.accessToken)
            async let ledgerData = MARLONBackend.shared.request(path: ledgerPath, accessToken: session.accessToken)
            let rows = try JSONDecoder().decode([StreakRow].self, from: await streakData)
            let entries = try JSONDecoder().decode([CoinEntry].self, from: await ledgerData)
            let balance = entries.reduce(Int64(0)) { $0 + $1.amount }
            let row = rows.first
            streak = StreakSnapshot(
                currentDays: row?.current_days ?? 0,
                longestDays: row?.longest_days ?? 0,
                coinBalance: balance
            )
        } catch {
            message = "No pudimos actualizar tu racha: \(error.localizedDescription)"
        }
    }

    /// Calls the SECURITY DEFINER RPC; identity, clock, reward and penalty
    /// are decided by Postgres, not by client-provided values.
    func claimDailyStreak() async {
        await perform {
            guard let session = self.session else { throw AccountError.missingSession }
            let body = try JSONEncoder().encode(ClaimPayload(p_timezone: TimeZone.current.identifier))
            let data = try await MARLONBackend.shared.request(
                path: "rest/v1/rpc/marlon_claim_daily_streak",
                method: "POST",
                accessToken: session.accessToken,
                body: body
            )
            let result = try JSONDecoder().decode(ClaimResponse.self, from: data)
            self.streak = StreakSnapshot(
                currentDays: result.current_days,
                longestDays: result.longest_days,
                coinBalance: result.coin_balance
            )

            if result.claimed {
                if result.penalty > 0 {
                    self.message = "Racha reiniciada. Se descontaron \(result.penalty.formatted()) monedas por inactividad."
                } else if result.reward > 0 {
                    self.message = "¡Ganaste \(result.reward.formatted()) monedas por tus 30 días!"
                } else {
                    self.message = "¡Día reclamado! Tu racha ahora es de \(result.current_days) días."
                }
            } else {
                self.message = "Ya reclamaste el día de hoy. Vuelve mañana."
            }
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isLoading else { return }
        isLoading = true
        message = nil
        defer { isLoading = false }
        do {
            try await operation()
        } catch {
            message = error.localizedDescription
        }
    }
}
