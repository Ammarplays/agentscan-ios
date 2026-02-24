import Foundation

/// Represents a scan request from an AI agent or automation workflow
struct ScanRequest: Identifiable, Codable {
    let id: UUID
    let message: String
    let status: ScanRequestStatus
    let createdAt: Date
    let expiresAt: Date
    let agentName: String?
    
    enum CodingKeys: String, CodingKey {
        case id, message, status
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case agentName = "agent_name"
    }
    
    var isExpired: Bool {
        Date() > expiresAt
    }
    
    var timeRemaining: String {
        let interval = expiresAt.timeIntervalSince(Date())
        if interval <= 0 { return "Expired" }
        let minutes = Int(interval / 60)
        if minutes < 60 { return "\(minutes)m remaining" }
        let hours = minutes / 60
        return "\(hours)h \(minutes % 60)m remaining"
    }
}

enum ScanRequestStatus: String, Codable {
    case pending
    case scanning
    case completed
    case expired
    case cancelled
    case rejected
}
