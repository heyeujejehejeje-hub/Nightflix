import Foundation

/// Public client configuration for MARLON's Supabase project.
/// The publishable key is intended for client apps; never put a secret/service_role key here.
enum MARLONSupabaseConfig {
    static let projectURL = URL(string: "https://hsccmujvfqvzfixmlfrk.supabase.co")!
    static let publishableKey = "sb_publishable_ag1HAchL2XQokiNfVAr7PQ_rYqmtQq9"
    static let keychainService = "com.marlon.app.auth"
}
