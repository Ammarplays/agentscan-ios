import SwiftUI
import SwiftData

/// View showing pending scan requests from AI agents
struct ScanRequestsView: View {
    @State private var requests: [ScanRequest] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedRequest: ScanRequest?
    @State private var showScanner = false
    
    var body: some View {
        NavigationStack {
            Group {
                if isLoading && requests.isEmpty {
                    ProgressView("Checking for requests...")
                } else if requests.isEmpty {
                    emptyState
                } else {
                    requestList
                }
            }
            .navigationTitle("Agent Requests")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: refresh) {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable { await loadRequests() }
            .task { await loadRequests() }
            .sheet(isPresented: $showScanner) {
                if let request = selectedRequest {
                    AgentScannerView(request: request) { pdfData, ocrText, pageCount in
                        await completeRequest(request, pdfData: pdfData, ocrText: ocrText, pageCount: pageCount)
                    }
                }
            }
            .alert("Error", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }
    
    // MARK: - Subviews
    
    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("No Pending Requests")
                .font(.title3)
                .fontWeight(.semibold)
            Text("When AI agents or automations request a document scan, it will appear here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
    
    private var requestList: some View {
        List {
            ForEach(requests) { request in
                ScanRequestCard(request: request) {
                    selectedRequest = request
                    Task {
                        try? await AgentScanAPIService.shared.acceptRequest(request.id)
                        showScanner = true
                    }
                } onReject: {
                    Task { await rejectRequest(request) }
                }
            }
        }
        .listStyle(.plain)
    }
    
    // MARK: - Actions
    
    private func refresh() {
        Task { await loadRequests() }
    }
    
    private func loadRequests() async {
        isLoading = true
        defer { isLoading = false }
        
        do {
            requests = try await AgentScanAPIService.shared.fetchPendingRequests()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    private func rejectRequest(_ request: ScanRequest) async {
        do {
            try await AgentScanAPIService.shared.rejectRequest(request.id)
            requests.removeAll { $0.id == request.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    private func completeRequest(
        _ request: ScanRequest,
        pdfData: Data,
        ocrText: String,
        pageCount: Int
    ) async {
        do {
            try await AgentScanAPIService.shared.completeRequest(
                request.id,
                pdfData: pdfData,
                ocrText: ocrText,
                pageCount: pageCount
            )
            requests.removeAll { $0.id == request.id }
            showScanner = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Request Card

struct ScanRequestCard: View {
    let request: ScanRequest
    let onAccept: () -> Void
    let onReject: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                Image(systemName: "cpu")
                    .foregroundStyle(.blue)
                Text(request.agentName ?? "AI Agent")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.blue)
                Spacer()
                Text(request.timeRemaining)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            
            // Message
            Text(request.message)
                .font(.body)
                .lineLimit(3)
            
            // Status indicator
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(request.status.rawValue.capitalized)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            
            // Actions
            if request.status == .pending {
                HStack(spacing: 12) {
                    Button(action: onReject) {
                        Label("Decline", systemImage: "xmark")
                            .font(.subheadline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                    
                    Button(action: onAccept) {
                        Label("Scan Now", systemImage: "doc.viewfinder")
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
    }
    
    private var statusColor: Color {
        switch request.status {
        case .pending: return .orange
        case .scanning: return .blue
        case .completed: return .green
        case .expired: return .gray
        case .cancelled, .rejected: return .red
        }
    }
}

// MARK: - Agent Scanner View (wraps existing scanner for request flow)

struct AgentScannerView: View {
    let request: ScanRequest
    let onComplete: (Data, String, Int) async -> Void
    
    @Environment(\.dismiss) private var dismiss
    @State private var isUploading = false
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                // Request info banner
                HStack {
                    Image(systemName: "cpu")
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading) {
                        Text("Requested by \(request.agentName ?? "AI Agent")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(request.message)
                            .font(.subheadline)
                            .fontWeight(.medium)
                    }
                    Spacer()
                }
                .padding()
                .background(.blue.opacity(0.1))
                .cornerRadius(12)
                .padding(.horizontal)
                
                // Scanner placeholder — integrate with existing DocumentScannerView
                VStack(spacing: 12) {
                    Image(systemName: "doc.viewfinder")
                        .font(.system(size: 64))
                        .foregroundStyle(.secondary)
                    Text("Scanner will open here")
                        .font(.headline)
                    Text("Use the existing VNDocumentCameraViewController")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
                
                if isUploading {
                    ProgressView("Uploading to agent...")
                        .padding()
                }
            }
            .navigationTitle("Scan for Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
