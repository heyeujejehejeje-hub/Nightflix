import Foundation
import SwiftUI
import Combine

enum MARLONSupabaseConfig {
    static var url: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "MARLONSupabaseURL") as? String,
              !value.isEmpty, !value.contains("YOUR_PROJECT") else { return nil }
        return URL(string: value)
    }
    static var anonKey: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "MARLONSupabaseAnonKey") as? String,
              !value.isEmpty, !value.contains("YOUR_ANON") else { return nil }
        return value
    }
}

struct MARLONProfile: Decodable, Identifiable {
    let id: UUID
    var username: String?
    var coins: Int
    var streak: Int
    var role: String
    var lastCheckIn: String?
    enum CodingKeys: String, CodingKey {
        case id, username, coins, streak, role
        case lastCheckIn = "last_check_in"
    }
}

struct MARLONChatMessage: Decodable, Identifiable {
    let id: UUID
    let userID: UUID
    let username: String?
    let body: String
    let createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id, username, body
        case userID = "user_id"
        case createdAt = "created_at"
    }
}

struct MARLONCommunityPost: Decodable, Identifiable {
    let id: UUID
    let userID: UUID
    let username: String?
    let body: String
    let createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id, username, body
        case userID = "user_id"
        case createdAt = "created_at"
    }
}

@MainActor
final class MARLONAccountStore: ObservableObject {
    @Published private(set) var profile: MARLONProfile?
    @Published private(set) var posts: [MARLONCommunityPost] = []
    @Published private(set) var chatMessages: [MARLONChatMessage] = []
    @Published var chatDraft = ""
    @Published private(set) var adminProfiles: [MARLONProfile] = []
    @Published private(set) var isLoading = false
    @Published private(set) var message: String?
    @Published private(set) var isAuthenticated = false
    @Published var email = ""
    @Published var password = ""
    @Published var username = ""
    @Published var newPost = ""

    private var accessToken: String? {
        get { UserDefaults.standard.string(forKey: "wero.supabase.access-token") }
        set {
            if let value = newValue { UserDefaults.standard.set(value, forKey: "wero.supabase.access-token") }
            else { UserDefaults.standard.removeObject(forKey: "wero.supabase.access-token") }
        }
    }

    init() {
        isAuthenticated = accessToken != nil
        if isAuthenticated { Task { await refreshAccount() } }
    }

    private var configured: Bool { MARLONSupabaseConfig.url != nil && MARLONSupabaseConfig.anonKey != nil }
    var isAdmin: Bool { profile?.role == "admin" }

    func signIn() async { await authenticate(path: "token?grant_type=password", signUp: false) }
    func signUp() async { await authenticate(path: "signup", signUp: true) }

    private func authenticate(path: String, signUp: Bool) async {
        guard let base = MARLONSupabaseConfig.url, let key = MARLONSupabaseConfig.anonKey else {
            message = "Configura MARLONSupabaseURL y MARLONSupabaseAnonKey en Info.plist."
            return
        }
        guard email.contains("@"), password.count >= 6 else {
            message = "Escribe un correo válido y una contraseña de al menos 6 caracteres."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            var payload: [String: Any] = ["email": email, "password": password]
            if signUp { payload["data"] = ["username": username] }
            guard let endpoint = URL(string: "auth/v1/\(path)", relativeTo: base)?.absoluteURL else { throw MARLONAPIError.notConfigured }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (data, response) = try await URLSession.shared.data(for: request)
            try Self.validate(response, data: data)
            let session = try JSONDecoder().decode(AuthResponse.self, from: data)
            if let token = session.accessToken {
                accessToken = token
                isAuthenticated = true
                await refreshAccount()
            } else {
                message = "Cuenta creada. Confirma tu correo y luego inicia sesión."
            }
        } catch { message = error.localizedDescription }
    }

    func refreshAccount() async {
        guard let token = accessToken else { isAuthenticated = false; return }
        do {
            let userData = try await get("auth/v1/user")
            let user = try JSONDecoder().decode(AuthUser.self, from: userData)
            let data = try await get("rest/v1/profiles?id=eq.\(user.id.uuidString)&select=id,username,coins,streak,role,last_check_in")
            profile = try JSONDecoder().decode([MARLONProfile].self, from: data).first
            isAuthenticated = true
            await loadCommunity()
            await loadChat()
            if isAdmin { await loadAdminProfiles() }
        } catch {
            if accessToken == token { message = error.localizedDescription }
        }
    }

    func claimDailyReward() async {
        do {
            let data = try await post("rest/v1/rpc/claim_daily_reward", body: [:])
            let result = try JSONDecoder().decode(CheckInResult.self, from: data)
            await refreshAccount()
            message = result.claimed ? "¡Ganaste +\(result.coinsAdded) monedas!" : "Ya reclamaste tu recompensa de hoy."
        } catch { message = error.localizedDescription }
    }

    func loadCommunity() async {
        do {
            let data = try await get("rest/v1/community_posts?select=id,user_id,username,body,created_at&order=created_at.desc&limit=40")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            posts = try decoder.decode([MARLONCommunityPost].self, from: data)
        } catch { message = error.localizedDescription }
    }

    func loadChat() async {
        do {
            let data = try await get("rest/v1/community_messages?select=id,user_id,username,body,created_at&order=created_at.desc&limit=100")
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            chatMessages = Array(try decoder.decode([MARLONChatMessage].self, from: data).reversed())
        } catch { message = error.localizedDescription }
    }

    func sendChatMessage() async {
        let text = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 500 else { return }
        do {
            _ = try await post("rest/v1/rpc/send_community_message", body: ["p_body": text])
            chatDraft = ""
            await loadChat()
        } catch { message = error.localizedDescription }
    }

    func loadAdminProfiles() async {
        guard isAdmin else { return }
        do {
            let data = try await get("rest/v1/profiles?select=id,username,coins,streak,role,last_check_in&order=created_at.desc&limit=100")
            adminProfiles = try JSONDecoder().decode([MARLONProfile].self, from: data)
        } catch { message = error.localizedDescription }
    }

    func adjustCoins(for userID: UUID, amount: Int) async {
        guard isAdmin else { message = "Permiso de administrador requerido."; return }
        do {
            _ = try await post("rest/v1/rpc/admin_adjust_coins", body: ["p_user_id": userID.uuidString, "p_amount": amount])
            await loadAdminProfiles()
            await refreshAccount()
            message = "Monedas actualizadas."
        } catch { message = error.localizedDescription }
    }

    func publishPost() async {
        let text = newPost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 1000 else { message = "La publicación debe tener entre 1 y 1000 caracteres."; return }
        do {
            _ = try await post("rest/v1/rpc/create_community_post", body: ["p_body": text])
            newPost = ""
            await loadCommunity()
        } catch { message = error.localizedDescription }
    }

    func signOut() {
        accessToken = nil
        profile = nil
        posts = []
        chatMessages = []
        adminProfiles = []
        isAuthenticated = false
        message = "Sesión cerrada."
    }

    private func get(_ path: String) async throws -> Data {
        try await request(path, method: "GET", body: nil)
    }
    private func post(_ path: String, body: [String: Any]) async throws -> Data {
        try await request(path, method: "POST", body: JSONSerialization.data(withJSONObject: body))
    }
    private func request(_ path: String, method: String, body: Data?) async throws -> Data {
        guard let base = MARLONSupabaseConfig.url, let key = MARLONSupabaseConfig.anonKey else { throw MARLONAPIError.notConfigured }
        guard let endpoint = URL(string: path, relativeTo: base)?.absoluteURL else { throw MARLONAPIError.notConfigured }
        var request = URLRequest(url: endpoint)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let accessToken { request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.validate(response, data: data)
        return data
    }
    private static func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw MARLONAPIError.server(String(data: data, encoding: .utf8) ?? "Error de servidor")
        }
    }
    private struct AuthResponse: Decodable {
        let accessToken: String?
        enum CodingKeys: String, CodingKey { case accessToken = "access_token" }
    }
    private struct AuthUser: Decodable { let id: UUID }
    private struct CheckInResult: Decodable {
        let claimed: Bool
        let coinsAdded: Int
        enum CodingKeys: String, CodingKey { case claimed; case coinsAdded = "coins_added" }
    }
}

private enum MARLONAPIError: LocalizedError {
    case notConfigured
    case server(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Supabase todavía no está configurado."
        case .server(let body): return body
        }
    }
}

struct MARLONAccountCommunityView: View {
    @StateObject private var store = MARLONAccountStore()
    @State private var showingSignUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if store.isAuthenticated {
                    accountCard
                    community
                    if store.isAdmin { adminPanel }
                } else {
                    authCard
                    featureStrip
                }
                if let message = store.message {
                    Label(message, systemImage: "info.circle.fill")
                        .font(.footnote).foregroundStyle(NF.textSecondary)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(NF.surfaceRaised, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(.horizontal, NF.gutter).padding(.top, 22).padding(.bottom, 38)
        }
        .background(NF.canvas.ignoresSafeArea())
        .task(id: store.isAuthenticated) {
            await store.refreshAccount()
            while !Task.isCancelled && store.isAuthenticated {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if !Task.isCancelled { await store.loadChat() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                NFWordmark(size: 31)
                Spacer()
                if store.isAuthenticated {
                    Text("MARLON CLUB").font(.system(size: 10, weight: .black)).tracking(1.6)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .background(.white.opacity(0.08), in: Capsule())
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(store.isAuthenticated ? "TU MUNDO. TU COMUNIDAD." : "BIENVENIDO A TU COMUNIDAD")
                    .font(.system(size: 10, weight: .black)).tracking(2.2).foregroundStyle(.cyan)
                Text(store.isAuthenticated ? "Qué bueno verte." : "Todo MARLON empieza aquí.")
                    .font(.system(size: 30, weight: .black, design: .rounded)).foregroundStyle(.white)
                Text(store.isAuthenticated
                     ? "Tu cuenta, tus recompensas y la gente que comparte tus gustos."
                     : "Crea tu perfil, gana monedas y conecta con otros fans.")
                    .font(.subheadline).foregroundStyle(NF.textSecondary)
            }
        }
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 23)
                .fill(LinearGradient(colors: [Color(red: 0.08, green: 0.25, blue: 0.34), NF.surface, NF.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "sparkles").font(.system(size: 76, weight: .ultraLight))
                        .foregroundStyle(.cyan.opacity(0.14)).padding(16)
                }
                .overlay(RoundedRectangle(cornerRadius: 23).stroke(.white.opacity(0.08), lineWidth: 1))
        }
    }

    private var featureStrip: some View {
        HStack(spacing: 10) {
            feature("gift.fill", "Premios diarios")
            feature("bitcoinsign.circle.fill", "Monedas")
            feature("person.3.fill", "Comunidad")
        }
    }

    private func feature(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title3).foregroundStyle(.cyan)
            Text(title).font(.system(size: 10, weight: .bold)).foregroundStyle(NF.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 15)
        .background(NF.surface, in: RoundedRectangle(cornerRadius: 15))
    }

    private var authCard: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image(systemName: showingSignUp ? "person.badge.plus" : "lock.open.fill")
                    .font(.title3).foregroundStyle(.cyan)
                    .frame(width: 42, height: 42).background(.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    Text(showingSignUp ? "Crear tu cuenta" : "Inicia sesión").font(.title3.bold())
                    Text(showingSignUp ? "Únete gratis a MARLON" : "Continúa donde lo dejaste")
                        .font(.caption).foregroundStyle(NF.textSecondary)
                }
            }
            if !configured {
                Label("Falta configurar Supabase en la app.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if showingSignUp {
                TextField("Nombre de usuario", text: $store.username).textContentType(.nickname).weroField()
            }
            TextField("Correo electrónico", text: $store.email)
                .textContentType(.emailAddress).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled().weroField()
            SecureField("Contraseña", text: $store.password)
                .textContentType(showingSignUp ? .newPassword : .password).weroField()
            Button {
                Task { if showingSignUp { await store.signUp() } else { await store.signIn() } }
            } label: {
                HStack {
                    Spacer()
                    if store.isLoading { ProgressView().tint(.black) }
                    else { Text(showingSignUp ? "Crear cuenta gratis" : "Entrar a MARLON").fontWeight(.bold) }
                    Spacer()
                }
                .padding(16).foregroundStyle(.black)
                .background(LinearGradient(colors: [.cyan, Color(red: 0.35, green: 0.82, blue: 1)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
            }
            .disabled(!configured || store.isLoading)
            Button(showingSignUp ? "Ya tengo cuenta · Iniciar sesión" : "¿Nuevo en MARLON? Crear cuenta") {
                withAnimation(.snappy) { showingSignUp.toggle() }
            }
            .font(.footnote.bold()).foregroundStyle(.cyan).frame(maxWidth: .infinity)
        }
        .padding(19).background(NF.surface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private var configured: Bool {
        MARLONSupabaseConfig.url != nil && MARLONSupabaseConfig.anonKey != nil
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("PERFIL MARLON").font(.system(size: 10, weight: .black)).tracking(1.8).foregroundStyle(.cyan)
                    Text(store.profile?.username ?? "Mi cuenta").font(.system(size: 25, weight: .black, design: .rounded))
                    Text(store.isAdmin ? "Cuenta de administrador" : "Miembro de la comunidad")
                        .font(.caption).foregroundStyle(NF.textSecondary)
                }
                Spacer()
                Button { store.signOut() } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).background(.white.opacity(0.08), in: Circle())
                }
                .accessibilityLabel("Cerrar sesión")
            }
            HStack(spacing: 11) {
                stat("MONEDAS", "\(store.profile?.coins ?? 0)", "bitcoinsign.circle.fill", .yellow)
                stat("RACHA", "\(store.profile?.streak ?? 0) días", "flame.fill", .orange)
            }
            Button { Task { await store.claimDailyReward() } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "gift.fill").font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Recompensa diaria").font(.subheadline.bold())
                        Text("Entra cada día y gana +10 monedas").font(.caption).opacity(0.78)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.bold())
                }
                .padding(15).foregroundStyle(.black)
                .background(LinearGradient(colors: [.cyan, Color(red: 0.38, green: 0.82, blue: 1)], startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 15))
            }
        }
        .padding(18).background(NF.surface, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.07), lineWidth: 1))
    }

    private func stat(_ title: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: symbol).font(.title2).foregroundStyle(color)
            Text(value).font(.title2.bold())
            Text(title).font(.caption2.bold()).tracking(1).foregroundStyle(NF.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(NF.surfaceRaised, in: RoundedRectangle(cornerRadius: 14))
    }

    private var adminPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Centro de control", systemImage: "shield.lefthalf.filled")
                    .font(.title3.bold()).foregroundStyle(.cyan)
                Spacer()
                Button { Task { await store.loadAdminProfiles() } } label: {
                    Image(systemName: "arrow.clockwise").font(.caption.bold())
                        .foregroundStyle(.cyan).padding(9).background(.cyan.opacity(0.1), in: Circle())
                }
            }
            Text("ADMINISTRACIÓN DE MIEMBROS")
                .font(.system(size: 9, weight: .black)).tracking(1.5).foregroundStyle(NF.textTertiary)
            if store.adminProfiles.isEmpty {
                Text("No hay usuarios para mostrar todavía.")
                    .font(.footnote).foregroundStyle(NF.textSecondary).padding(.vertical, 8)
            }
            ForEach(store.adminProfiles) { user in
                HStack(spacing: 11) {
                    Image(systemName: "person.crop.circle.fill").font(.title2).foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(user.username ?? "Usuario MARLON").font(.subheadline.bold())
                        Text("\(user.coins) monedas · \(user.role)").font(.caption).foregroundStyle(NF.textSecondary)
                    }
                    Spacer()
                    Button("+10") { Task { await store.adjustCoins(for: user.id, amount: 10) } }
                        .font(.caption.bold()).buttonStyle(.bordered).tint(.cyan)
                    Button("-10") { Task { await store.adjustCoins(for: user.id, amount: -10) } }
                        .font(.caption.bold()).buttonStyle(.bordered).tint(.orange)
                }
                .padding(11).background(NF.surfaceRaised, in: RoundedRectangle(cornerRadius: 13))
            }
        }
        .padding(17).background(NF.surface, in: RoundedRectangle(cornerRadius: 20))
    }

    private var community: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Chat MARLON").font(.system(size: 23, weight: .black, design: .rounded))
                    Text("Habla con la comunidad").font(.caption).foregroundStyle(NF.textSecondary)
                }
                Spacer()
                Button { Task { await store.loadChat() } } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(.cyan)
                        .padding(10).background(.cyan.opacity(0.1), in: Circle())
                }
                .accessibilityLabel("Actualizar chat")
            }
            VStack(spacing: 10) {
                if store.chatMessages.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 28)).foregroundStyle(.cyan)
                        Text("El chat está esperando su primer mensaje").font(.subheadline.bold())
                        Text("Saluda a todos y empieza la conversación.")
                            .font(.caption).foregroundStyle(NF.textSecondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 25)
                } else {
                    ForEach(store.chatMessages) { item in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "person.crop.circle.fill").font(.title3).foregroundStyle(.cyan)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.username ?? "Usuario MARLON").font(.caption.bold()).foregroundStyle(.white)
                                    Spacer()
                                    Text(item.createdAt, style: .time).font(.caption2).foregroundStyle(NF.textTertiary)
                                }
                                Text(item.body).font(.subheadline).foregroundStyle(NF.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(12).background(NF.surfaceRaised, in: RoundedRectangle(cornerRadius: 13))
                    }
                }
            }
            VStack(alignment: .trailing, spacing: 9) {
                TextField("Escribe un mensaje…", text: $store.chatDraft, axis: .vertical)
                    .lineLimit(1...4).weroField()
                HStack {
                    Text("Máximo 500 caracteres").font(.caption2).foregroundStyle(NF.textTertiary)
                    Spacer()
                    Button { Task { await store.sendChatMessage() } } label: {
                        Label("Enviar", systemImage: "paperplane.fill")
                            .font(.caption.bold()).padding(.horizontal, 16).padding(.vertical, 10)
                            .foregroundStyle(.black).background(.cyan, in: Capsule())
                    }
                    .disabled(store.chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.chatDraft.count > 500)
                }
            }
        }
        .padding(16).background(NF.surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.07), lineWidth: 1))
    }
}

private extension View {
    func weroField() -> some View {
        padding(13).background(NF.surfaceRaised, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(.white).tint(.cyan)
    }
}
