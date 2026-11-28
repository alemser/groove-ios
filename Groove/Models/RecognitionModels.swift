import Foundation

// MARK: - Recognition providers (wire models for the `/identity/*` proxy → groove-identity)

struct ProviderSlot: Decodable, Identifiable, Hashable {
    var id: String
    var displayName: String?
    var enabled: Bool
    var configured: Bool

    var label: String { displayName?.nonEmpty ?? id.capitalized }
}

/// Whether a cloud service names new records on this board. groove-identity
/// decides it (`cloud_status`, its `RecognitionConfig.CloudStatus`); the app
/// only reads it.
enum CloudStatus: String, Decodable {
    /// At least one provider is on and has its credentials.
    case on
    /// Offline Mode is off, but no provider is both on and set up: the board
    /// recognises only what it already knows, as in Offline Mode.
    case noProvider = "no_provider"
    /// The owner turned Offline Mode on.
    case offline

    /// Only the local index names a record: the unknown-record card says
    /// "Cloud recognition is off" rather than "No service recognised it".
    var localOnly: Bool { self != .on }

    /// The owner chose how records get named: a provider, or Offline Mode.
    /// Home's setup card stops asking, and Home's banner stays away.
    var recognitionChosen: Bool { self != .noProvider }

    /// Home's banner and the Providers screen's status line while no provider runs.
    static let offMessage = "Cloud recognition is off. Oceano recognises only records it already knows; for a new one it will ask you which record is playing."
}

/// Credentials form state for a built-in provider (ACRCloud/AudD); secrets
/// arrive redacted, never the real value.
struct BuiltinProviderView: Decodable {
    var name: String?
    var enabled: Bool?
    var host: String?
    var apiKey: String?
    var apiSecret: String?
    var configured: Bool
}

struct RecognitionProvidersState: Decodable {
    /// When true, recognition is fully paused — groove-identity skips every
    /// acoustic hint, not just the cloud/local chain (that's `offline`,
    /// below). The user-facing "pause recognition" toggle.
    var suspended: Bool
    /// When true, groove-identity never enters this chain at all — only the
    /// local fingerprint index runs. A miss is routed to the pending-
    /// association flow ("Needs Association" in Library) instead of retrying
    /// through these providers.
    var offline: Bool
    var cloudStatus: CloudStatus
    var chainMode: String
    var minConfidence: Double
    var chain: [ProviderSlot]
    var builtins: [String: BuiltinProviderView]
    var customProviders: [CustomProviderConfig]

    /// The Providers screen's first line. Nil in Offline Mode, whose own switch says it.
    var statusLine: String? {
        switch cloudStatus {
        case .on:
            let names = chain.filter { $0.enabled && $0.configured }.map(\.label)
            return "Cloud recognition is on: \(names.joined(separator: ", "))"
        case .noProvider:
            return CloudStatus.offMessage
        case .offline:
            return nil
        }
    }
}

struct ProviderEnabledRequest: Encodable {
    var enabled: Bool
}

struct ProviderCredentialsRequest: Encodable {
    var host: String?
    var apiKey: String?
    var apiSecret: String?
}

struct ProviderOrderRequest: Encodable {
    var order: [String]
}

// MARK: - Custom recognition providers

/// Auth mode values a custom provider can use (Oceano parity).
enum CustomProviderAuthMode: String, CaseIterable, Identifiable {
    case bearerToken = "bearer_token"
    case headerToken = "header_token"
    case headerKeySecret = "header_key_secret"
    case formToken = "form_token"
    case formKeySecret = "form_key_secret"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bearerToken: return "Bearer token"
        case .headerToken: return "Header token"
        case .headerKeySecret: return "Header key + secret"
        case .formToken: return "Form token"
        case .formKeySecret: return "Form key + secret"
        }
    }
}

struct CustomProviderAuthConfig: Codable, Hashable {
    var mode: String
    var token: String?
    var apiKey: String?
    var apiSecret: String?
    var tokenHeader: String?
    var tokenField: String?
    var keyField: String?
    var secretField: String?
    var keyHeader: String?
    var secretHeader: String?
}

struct CustomProviderRequestConfig: Codable, Hashable {
    var audioField: String?
    var timeoutSecs: Int?
}

struct CustomProviderFieldMap: Codable, Hashable {
    var title: String?
    var artist: String?
    var album: String?
    var score: String?
    var durationMs: String?
    var matchOffsetMs: String?
    var isrc: String?
}

struct CustomProviderResponseConfig: Codable, Hashable {
    var matchPath: String?
    var fields: CustomProviderFieldMap?
}

struct CustomProviderConfig: Codable, Identifiable, Hashable {
    var id: String
    var displayName: String
    var endpointUrl: String
    var auth: CustomProviderAuthConfig
    var request: CustomProviderRequestConfig?
    var response: CustomProviderResponseConfig?
}

/// Body shape for `POST /identity/recognition/custom-providers` — distinct from
/// `CustomProviderConfig` (used for reads and `PUT` updates).
struct CustomProviderCreateRequest: Encodable {
    var id: String
    var displayName: String
    var endpointUrl: String
    var auth: CustomProviderAuthConfig
    var request: CustomProviderRequestConfig
    var response: CustomProviderResponseConfig
    var enabled: Bool?
}

struct ParseSampleRecommendation: Decodable {
    var matchPath: String?
    var fields: CustomProviderFieldMap?
}

struct ParseSampleResponse: Decodable {
    var inferred: Bool
    var recommended: ParseSampleRecommendation?
    var message: String?
}

// MARK: - Recognition provider usage / observability

/// Per-provider recognition telemetry for the "Local index & providers usage"
/// panel — mirrors `internal/observability/query_providers.go`'s `ProviderUsageRow`.
struct ProviderUsageRow: Decodable, Identifiable {
    var provider: String
    var calls: Int
    var matched: Int
    var used: Int
    var noMatch: Int
    var belowConfidence: Int
    var rateLimited: Int
    var errors: Int
    var avgLatencyMs: Int
    var cloud: Bool

    var id: String { provider }
}

/// Local fingerprint-index recognition stats — mirrors `LocalIndexStats`.
struct LocalIndexStats: Decodable {
    var hits: Int
    var misses: Int
    var errors: Int
    var hitRate: Double
    var hitRateWhenFingerprint: Double
    var fingerprintedCaptures: Int
    var capturesWonByLocal: Int
}

struct LocalUsageSummary: Decodable {
    var index: LocalIndexStats
}

struct ProviderUsageRollup: Decodable {
    var periodDays: Int
    var providers: [ProviderUsageRow]
    var local: LocalUsageSummary
}
