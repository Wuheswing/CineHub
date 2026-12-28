import Foundation

enum BundledDefaults {
    private static let localOverrides: [String: Any] = loadPlist(named: "Secrets.local")
    private static let defaults: [String: Any] = loadPlist(named: "BundledDefaults")

    static var tmdbAPIKey: String { value(forKey: "TMDBAPIKey") }
    static var tmdbAPIBaseURL: String { value(forKey: "TMDBAPIBaseURL") }
    static var tmdbImageBaseURL: String { value(forKey: "TMDBImageBaseURL") }
    static var baiduAppKey: String { value(forKey: "BaiduAppKey") }
    static var baiduAppSecret: String { value(forKey: "BaiduAppSecret") }
    static var baiduAccessToken: String { value(forKey: "BaiduAccessToken") }
    static var baiduRefreshToken: String { value(forKey: "BaiduRefreshToken") }
    static var baiduRootPath: String { value(forKey: "BaiduRootPath") }

    private static func value(forKey key: String) -> String {
        if let local = (localOverrides[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !local.isEmpty {
            return local
        }
        if let fallback = (defaults[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fallback.isEmpty {
            return fallback
        }
        return ""
    }

    private static func loadPlist(named name: String) -> [String: Any] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return [:]
        }
        return dict
    }
}
