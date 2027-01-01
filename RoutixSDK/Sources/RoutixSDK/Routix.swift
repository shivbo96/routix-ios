import Foundation
import UIKit

public class Routix {
    public static let shared = Routix()
    private init() {}

    private let version = "1.0.8"
    private var apiKey: String?
    private let baseUrl: String = "https://api.routix.link"

    /// Global observer for attribution events.
    /// Set this closure to handle navigation or analytics whenever a match is found.
    public var onAttribution: ((RoutixMatch) -> Void)?

    // MARK: - Initialization

    public func initialize(apiKey: String) {
        self.apiKey = apiKey
    }

    // MARK: - Deep Link Handling (Layer 1 — Universal Links)

    /// Call this from `AppDelegate` or `SceneDelegate` when a Universal Link opens your app.
    ///
    /// This handles the case where the app is **already installed** and iOS opens it
    /// directly via Universal Links. This is 100% accurate attribution — no fingerprinting needed.
    ///
    /// ```swift
    /// // In AppDelegate:
    /// func application(_ application: UIApplication,
    ///                  continue userActivity: NSUserActivity,
    ///                  restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
    ///     if let url = userActivity.webpageURL {
    ///         Routix.shared.handleDeepLink(url: url) { match in
    ///             // handle attribution
    ///         }
    ///     }
    ///     return true
    /// }
    /// ```
    public func handleDeepLink(url: URL, completion: @escaping (RoutixMatch?) -> Void) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let shortCode = components.queryItems?.first(where: {
                  $0.name == "code" || $0.name == "ref"
              })?.value else {
            completion(nil)
            return
        }

        let match = RoutixMatch(
            success: true,
            shortCode: shortCode,
            originalUrl: url.absoluteString,
            matchSource: "universal_link",
            confidence: 1.0,
            metadata: nil,
            timestamp: ISO8601DateFormatter().string(from: Date())
        )
        onAttribution?(match)
        completion(match)
    }

    // MARK: - Attribution Resolution (Layer 2 + 3 — Clipboard + Fingerprint)

    /// Resolves the attribution for this install.
    ///
    /// - Parameter enableClipboard: When `true`, reads the system clipboard for an `rtx_` prefixed
    ///   token. Useful for deferred deep linking on iOS when the app was not installed at click time.
    ///   Note: On iOS 16+, this may trigger a system permission prompt.
    /// - Parameter completion: Called with a `RoutixMatch` if attribution is found, or `nil` if not.
    public func resolve(enableClipboard: Bool = false, completion: @escaping (RoutixMatch?) -> Void) {
        guard apiKey != nil else {
            print("[Routix] SDK not initialized. Call initialize() first.")
            completion(nil)
            return
        }

        // Idempotency: Only resolve once per install
        if UserDefaults.standard.bool(forKey: "routix_resolved") {
            completion(nil)
            return
        }

        var token: String? = nil

        // Layer 2: Clipboard token fallback
        if enableClipboard {
            if let content = UIPasteboard.general.string, content.hasPrefix("rtx_") {
                token = String(content.dropFirst(4)) // Strip 'rtx_' prefix
            }
        }

        // Layer 3: Send device fingerprint to server (always runs)
        executeResolve(token: token, completion: completion)
    }

    private func executeResolve(token: String?, completion: @escaping (RoutixMatch?) -> Void) {
        let deviceInfo = getDeviceInfo()
        let payload: [String: Any] = [
            "install_referrer": token as Any,
            "device_info": deviceInfo
        ]

        makePostRequest(endpoint: "/api/v1/sdk/resolve", payload: payload) { data in
            guard let data = data else {
                completion(nil)
                return
            }

            do {
                let match = try JSONDecoder().decode(RoutixMatch.self, from: data)
                self.adoptReferral(data) { attached in
                    guard attached else { completion(nil); return }
                    if match.success {
                        UserDefaults.standard.set(true, forKey: "routix_resolved")
                        self.onAttribution?(match)
                    }
                    completion(match)
                }
            } catch {
                print("[Routix] Decode error: \(error)")
                completion(nil)
            }
        }
    }

    // MARK: - Conversion Tracking

    /// The server already counts the install when `resolve()` runs, so this sends nothing
    /// (a second event would count the install twice). Kept so existing apps still build.
    public func trackInstall(code: String) {
        print("[Routix] trackInstall: nothing to send, resolve() already counts the install.")
    }

    /// Track a lead event attributed to a specific link.
    public func trackLead(code: String, metadata: [String: Any]? = nil) {
        trackEvent(code: code, type: "lead", metadata: metadata)
    }

    /// Track a sale/revenue event attributed to a specific link.
    public func trackSale(code: String, amount: Double, currency: String = "USD") {
        trackEvent(code: code, type: "sale", metadata: ["amount": amount, "currency": currency])
    }

    /// Track a custom event attributed to a specific link.
    public func trackLinkEvent(code: String, eventType: String, metadata: [String: Any]? = nil) {
        var combined: [String: Any] = metadata ?? [:]
        combined["event_type"] = eventType
        trackEvent(code: code, type: "track", metadata: combined)
    }

    /// Track a workspace-level custom event independent of any link.
    private var journeySession = UUID().uuidString
    private let journeyLock = NSLock()
    private var journeyWaiters: [(String?) -> Void] = []
    private var journeyKey: String { "routix_journey:\(apiKey ?? "")" }
    public func setJourneyToken(_ token: String) { UserDefaults.standard.set(token, forKey: journeyKey) }
    public func resetIdentity() { UserDefaults.standard.removeObject(forKey: journeyKey); journeySession = UUID().uuidString }
    public func getJourneyToken(completion: @escaping (String?) -> Void) {
        if let saved = UserDefaults.standard.string(forKey: journeyKey) { completion(saved); return }
        guard apiKey != nil else { completion(nil); return }
        journeyLock.lock()
        journeyWaiters.append(completion)
        let shouldStart = journeyWaiters.count == 1
        journeyLock.unlock()
        guard shouldStart else { return }
        makePostRequest(endpoint: "/api/v1/journeys/start", payload: [:]) { data in
            let result = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let token = (result?["data"] as? [String: Any])?["journey_token"] as? String
            if let token = token { self.setJourneyToken(token) }
            self.journeyLock.lock()
            let waiters = self.journeyWaiters
            self.journeyWaiters = []
            self.journeyLock.unlock()
            waiters.forEach { $0(token) }
        }
    }
    /// Call right after a user registers. Shows up as "Signed up" in the User Journey Funnel.
    public func trackSignup(metadata: [String: Any] = [:]) { trackCustomEvent(eventType: "signup", metadata: metadata) }
    /// Call right after a user logs in.
    public func trackLogin(metadata: [String: Any] = [:]) { trackCustomEvent(eventType: "login", metadata: metadata) }
    /// Sends a "logout" event, then clears the local journey so the next person on this device starts fresh.
    public func logout(metadata: [String: Any] = [:]) {
        getJourneyToken { token in
            guard let token = token else { self.resetIdentity(); return }
            let payload: [String: Any] = ["journey_token": token, "event_name": "logout", "event_id": UUID().uuidString,
                "timestamp": ISO8601DateFormatter().string(from: Date()), "session_id": self.journeySession, "platform": "ios", "properties": metadata]
            self.makePostRequest(endpoint: "/api/v1/journeys/events", payload: payload) { _ in self.resetIdentity() }
        }
    }
    public func trackScreen(name: String, metadata: [String: Any] = [:]) {
        var properties = metadata
        properties["screen_name"] = name
        trackCustomEvent(eventType: "screen_view", metadata: properties)
    }
    public func trackCustomEvent(eventType: String, metadata: [String: Any]? = nil) {
        let eventId = metadata?["event_id"] as? String ?? UUID().uuidString
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let name = serverEventName(eventType)
        getJourneyToken { token in
            guard let token = token else { return }
            let payload: [String: Any] = ["journey_token": token, "event_name": name, "event_id": eventId,
                "timestamp": timestamp, "session_id": self.journeySession, "platform": "ios", "properties": metadata ?? [:]]
            self.makePostRequest(endpoint: "/api/v1/journeys/events", payload: payload) { data in
                if data == nil { self.makePostRequest(endpoint: "/api/v1/journeys/events", payload: payload) { _ in } }
            }
        }
    }
    /// The server only accepts lowercase letters, digits and "_", starting with a letter,
    /// so "Add To Cart" is sent as "add_to_cart".
    private func serverEventName(_ raw: String) -> String {
        let name = raw.lowercased()
            .replacingOccurrences(of: "[^a-z0-9_]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return name.first?.isNumber == true ? "event_" + name : name
    }
    private func trackEvent(code: String, type: String, metadata: [String: Any]? = nil) {
        var properties = metadata ?? [:]
        properties["link_code"] = code
        trackCustomEvent(eventType: type == "track" ? (properties["event_type"] as? String ?? "activity") : type, metadata: properties)
    }
    private func adoptReferral(_ data: Data, completion: @escaping (Bool) -> Void) {
        let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let referral = result?["referral"] as? [String: Any], let token = referral["journey_token"] as? String else { completion(true); return }
        getJourneyToken { previous in
            guard let previous = previous else { completion(false); return }
            self.makePostRequest(endpoint: "/api/v1/journeys/attach", payload: ["journey_token": previous, "referral_token": token]) { data in
                let result = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                guard let joined = (result?["data"] as? [String: Any])?["journey_token"] as? String else { completion(false); return }
                self.setJourneyToken(joined)
                completion(true)
            }
        }
    }

    private func makePostRequest(endpoint: String, payload: [String: Any], completion: @escaping (Data?) -> Void) {
        guard let url = URL(string: "\(baseUrl)\(endpoint)"),
              let currentApiKey = apiKey else { completion(nil); return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5.0 // Prevent hanging on bad networks
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(currentApiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("ios-\(version)", forHTTPHeaderField: "X-SDK-Version")

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        } catch {
            return
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                print("[Routix] Network error: \(error.localizedDescription)")
                completion(nil)
                return
            }
            completion(data)
        }.resume()
    }

    // MARK: - Device Info (used for fingerprint matching)

    private func getDeviceInfo() -> [String: Any] {
        let device = UIDevice.current
        let screen = UIScreen.main.bounds
        let defaults = UserDefaults.standard

        // 1. Anonymous Device ID
        var anonId = defaults.string(forKey: "routix_anon_id")
        if anonId == nil {
            anonId = UUID().uuidString.lowercased()
            defaults.set(anonId, forKey: "routix_anon_id")
        }

        // 2. First Open Timestamp
        var firstOpen = defaults.string(forKey: "routix_first_open")
        if firstOpen == nil {
            firstOpen = ISO8601DateFormatter().string(from: Date())
            defaults.set(firstOpen, forKey: "routix_first_open")
        }

        return [
            "sdk_version": "ios-\(version)",
            "app_id": Bundle.main.bundleIdentifier ?? "",
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            "build_number": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "os": "ios",
            "os_version": device.systemVersion,
            "manufacturer": "Apple",
            "model": device.model, // e.g. "iPhone"
            "model_identifier": deviceModelIdentifier(), // e.g. "iPhone18,2"
            "screen_width": Int(screen.width),
            "screen_height": Int(screen.height),
            "locale": Locale.current.identifier,
            "timezone": TimeZone.current.identifier,
            "anonymous_device_id": anonId ?? "",
            "first_open_timestamp": firstOpen ?? ""
        ]
    }

    private func deviceModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
        return identifier
    }
}
