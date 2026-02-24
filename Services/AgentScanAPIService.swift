import Foundation
import UIKit

/// Service that connects the iOS app to the AgentsCan Cloud API
/// Handles device pairing, receiving scan requests, and uploading results
actor AgentScanAPIService {
    static let shared = AgentScanAPIService()
    
    private var baseURL: URL?
    private var deviceToken: String?
    private var deviceId: String?
    private var apiKey: String?
    private var pollTask: Task<Void, Never>?
    
    // MARK: - Configuration
    
    private let defaults = UserDefaults.standard
    
    private enum Keys {
        static let baseURL = "agentscan_api_url"
        static let deviceToken = "agentscan_device_token"
        static let deviceId = "agentscan_device_id"
        static let apiKey = "agentscan_api_key"
        static let isEnabled = "agentscan_api_enabled"
    }
    
    var isConfigured: Bool {
        defaults.string(forKey: Keys.baseURL) != nil &&
        defaults.string(forKey: Keys.deviceId) != nil
    }
    
    var isEnabled: Bool {
        get { defaults.bool(forKey: Keys.isEnabled) }
        set { defaults.set(newValue, forKey: Keys.isEnabled) }
    }
    
    // MARK: - Pairing
    
    struct PairingInfo: Codable {
        let serverURL: String
        let apiKey: String
        
        enum CodingKeys: String, CodingKey {
            case serverURL = "server_url"
            case apiKey = "api_key"
        }
    }
    
    /// Pair this device with the AgentsCan API using QR code data
    func pair(with info: PairingInfo) async throws {
        let url = URL(string: info.serverURL)!
        self.baseURL = url
        self.apiKey = info.apiKey
        
        defaults.set(info.serverURL, forKey: Keys.baseURL)
        defaults.set(info.apiKey, forKey: Keys.apiKey)
        
        // Register this device
        let deviceName = await UIDevice.current.name
        let body: [String: Any] = [
            "device_name": deviceName,
            "platform": "ios",
            "device_token": self.deviceToken ?? ""
        ]
        
        let response: PairResponse = try await post(
            path: "/api/v1/devices/pair",
            body: body
        )
        
        self.deviceId = response.id
        defaults.set(response.id, forKey: Keys.deviceId)
        
        // Start polling for requests
        startPolling()
    }
    
    struct PairResponse: Codable {
        let id: String
        let deviceName: String
        let pairedAt: String
        
        enum CodingKeys: String, CodingKey {
            case id
            case deviceName = "device_name"
            case pairedAt = "paired_at"
        }
    }
    
    /// Unpair this device
    func unpair() async throws {
        guard let deviceId = defaults.string(forKey: Keys.deviceId) else { return }
        try await delete(path: "/api/v1/devices/\(deviceId)")
        
        defaults.removeObject(forKey: Keys.baseURL)
        defaults.removeObject(forKey: Keys.deviceId)
        defaults.removeObject(forKey: Keys.apiKey)
        defaults.set(false, forKey: Keys.isEnabled)
        
        stopPolling()
    }
    
    // MARK: - Push Notification Token
    
    func updatePushToken(_ token: String) {
        self.deviceToken = token
        // If already paired, update the server
        if isConfigured {
            Task {
                try? await post(
                    path: "/api/v1/devices/\(defaults.string(forKey: Keys.deviceId) ?? "")/token",
                    body: ["device_token": token]
                )
            }
        }
    }
    
    // MARK: - Scan Requests
    
    /// Fetch pending scan requests for this device
    func fetchPendingRequests() async throws -> [ScanRequest] {
        let response: RequestListResponse = try await get(
            path: "/api/v1/device/requests"
        )
        return response.requests
    }
    
    struct RequestListResponse: Codable {
        let requests: [ScanRequest]
    }
    
    /// Accept a scan request (mark as "scanning")
    func acceptRequest(_ requestId: UUID) async throws {
        let _: EmptyResponse = try await post(
            path: "/api/v1/device/requests/\(requestId.uuidString)/accept",
            body: [:]
        )
    }
    
    /// Reject a scan request
    func rejectRequest(_ requestId: UUID) async throws {
        let _: EmptyResponse = try await post(
            path: "/api/v1/device/requests/\(requestId.uuidString)/reject",
            body: [:]
        )
    }
    
    /// Upload scan result (PDF + OCR text) for a completed request
    func completeRequest(
        _ requestId: UUID,
        pdfData: Data,
        ocrText: String,
        pageCount: Int
    ) async throws {
        guard let url = buildURL(path: "/api/v1/device/requests/\(requestId.uuidString)/complete") else {
            throw APIError.notConfigured
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        addAuth(to: &request)
        
        let boundary = UUID().uuidString
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        
        var body = Data()
        
        // PDF file
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"pdf\"; filename=\"scan.pdf\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/pdf\r\n\r\n".data(using: .utf8)!)
        body.append(pdfData)
        body.append("\r\n".data(using: .utf8)!)
        
        // OCR text
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"ocr_text\"\r\n\r\n".data(using: .utf8)!)
        body.append(ocrText.data(using: .utf8)!)
        body.append("\r\n".data(using: .utf8)!)
        
        // Page count
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"page_count\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(pageCount)".data(using: .utf8)!)
        body.append("\r\n".data(using: .utf8)!)
        
        // Close boundary
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        
        request.httpBody = body
        
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw APIError.uploadFailed
        }
    }
    
    // MARK: - Polling
    
    func startPolling() {
        guard isEnabled else { return }
        stopPolling()
        
        pollTask = Task {
            while !Task.isCancelled {
                do {
                    let requests = try await fetchPendingRequests()
                    if !requests.isEmpty {
                        await MainActor.run {
                            NotificationCenter.default.post(
                                name: .newScanRequestsReceived,
                                object: nil,
                                userInfo: ["requests": requests]
                            )
                        }
                    }
                } catch {
                    print("[AgentScanAPI] Poll error: \(error)")
                }
                
                // Poll every 10 seconds
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
    
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }
    
    // MARK: - HTTP Helpers
    
    private func buildURL(path: String) -> URL? {
        guard let baseString = defaults.string(forKey: Keys.baseURL) else { return nil }
        return URL(string: baseString + path)
    }
    
    private func addAuth(to request: inout URLRequest) {
        if let key = defaults.string(forKey: Keys.apiKey) {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if let deviceId = defaults.string(forKey: Keys.deviceId) {
            request.setValue(deviceId, forHTTPHeaderField: "X-Device-ID")
        }
    }
    
    private func get<T: Codable>(path: String) async throws -> T {
        guard let url = buildURL(path: path) else { throw APIError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        addAuth(to: &request)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw APIError.requestFailed
        }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: data)
    }
    
    private func post<T: Codable>(path: String, body: [String: Any]) async throws -> T {
        guard let url = buildURL(path: path) else { throw APIError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        addAuth(to: &request)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw APIError.requestFailed
        }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: data)
    }
    
    private func delete(path: String) async throws {
        guard let url = buildURL(path: path) else { throw APIError.notConfigured }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        addAuth(to: &request)
        
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw APIError.requestFailed
        }
    }
    
    struct EmptyResponse: Codable {}
    
    enum APIError: LocalizedError {
        case notConfigured
        case requestFailed
        case uploadFailed
        
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "AgentsCan API not configured. Pair your device first."
            case .requestFailed: return "API request failed."
            case .uploadFailed: return "Failed to upload scan result."
            }
        }
    }
}

// MARK: - Notifications

extension Notification.Name {
    static let newScanRequestsReceived = Notification.Name("newScanRequestsReceived")
}
