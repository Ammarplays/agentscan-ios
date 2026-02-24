import SwiftUI
import AVFoundation

/// View for pairing the device with the AgentsCan Cloud API
/// Shows QR scanner to scan pairing code from the web dashboard
struct APIPairingView: View {
    @State private var isPaired = false
    @State private var showQRScanner = false
    @State private var showManualEntry = false
    @State private var serverURL = ""
    @State private var apiKey = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var pairingSuccess = false
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                if isPaired {
                    pairedView
                } else {
                    unpairedView
                }
            }
            .padding()
            .navigationTitle("Agent API")
            .task { await checkPairingStatus() }
            .sheet(isPresented: $showQRScanner) {
                QRScannerView { code in
                    handleQRCode(code)
                }
            }
            .sheet(isPresented: $showManualEntry) {
                manualEntrySheet
            }
            .alert("Paired!", isPresented: $pairingSuccess) {
                Button("OK") {}
            } message: {
                Text("Your device is now connected. AI agents can request document scans from you.")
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
    
    // MARK: - Unpaired State
    
    private var unpairedView: some View {
        VStack(spacing: 24) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 64))
                .foregroundStyle(.blue)
            
            VStack(spacing: 8) {
                Text("Connect to AI Agents")
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text("Pair your device to allow AI agents and automations (n8n, Zapier, custom agents) to request document scans from you.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            
            VStack(spacing: 12) {
                Button(action: { showQRScanner = true }) {
                    Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                
                Button(action: { showManualEntry = true }) {
                    Label("Enter Manually", systemImage: "keyboard")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            
            // Privacy note
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your privacy is protected")
                        .font(.caption)
                        .fontWeight(.semibold)
                    Text("You always choose whether to scan. Documents are only shared when you explicitly approve each request.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(Color(.systemGroupedBackground))
            .cornerRadius(12)
        }
    }
    
    // MARK: - Paired State
    
    private var pairedView: some View {
        VStack(spacing: 24) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green)
            
            VStack(spacing: 8) {
                Text("Connected")
                    .font(.title2)
                    .fontWeight(.bold)
                
                Text("Your device is paired and ready to receive scan requests from AI agents.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            
            // API toggle
            Toggle(isOn: .init(
                get: { AgentScanAPIService.shared.isEnabled },
                set: { newValue in
                    Task {
                        await AgentScanAPIService.shared.isEnabled = newValue
                        if newValue {
                            await AgentScanAPIService.shared.startPolling()
                        } else {
                            await AgentScanAPIService.shared.stopPolling()
                        }
                    }
                }
            )) {
                VStack(alignment: .leading) {
                    Text("Accept Requests")
                    Text("When off, agents can't reach this device")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .background(Color(.systemGroupedBackground))
            .cornerRadius(12)
            
            Spacer()
            
            Button(role: .destructive, action: unpair) {
                Label("Unpair Device", systemImage: "link.badge.minus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }
    
    // MARK: - Manual Entry
    
    private var manualEntrySheet: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Server URL", text: $serverURL)
                        .textContentType(.URL)
                        .autocapitalization(.none)
                        .keyboardType(.URL)
                }
                Section("API Key") {
                    SecureField("API Key", text: $apiKey)
                        .autocapitalization(.none)
                }
                Section {
                    Button("Connect") {
                        Task { await pairManually() }
                    }
                    .disabled(serverURL.isEmpty || apiKey.isEmpty || isLoading)
                }
            }
            .navigationTitle("Manual Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showManualEntry = false }
                }
            }
            .overlay {
                if isLoading {
                    ProgressView("Connecting...")
                        .padding()
                        .background(.ultraThinMaterial)
                        .cornerRadius(12)
                }
            }
        }
    }
    
    // MARK: - Actions
    
    private func checkPairingStatus() async {
        isPaired = await AgentScanAPIService.shared.isConfigured
    }
    
    private func handleQRCode(_ code: String) {
        showQRScanner = false
        
        guard let data = code.data(using: .utf8),
              let info = try? JSONDecoder().decode(AgentScanAPIService.PairingInfo.self, from: data) else {
            errorMessage = "Invalid QR code. Please scan the code from the AgentsCan dashboard."
            return
        }
        
        Task {
            isLoading = true
            defer { isLoading = false }
            
            do {
                try await AgentScanAPIService.shared.pair(with: info)
                isPaired = true
                pairingSuccess = true
            } catch {
                errorMessage = "Failed to pair: \(error.localizedDescription)"
            }
        }
    }
    
    private func pairManually() async {
        isLoading = true
        defer { isLoading = false }
        
        let info = AgentScanAPIService.PairingInfo(
            serverURL: serverURL,
            apiKey: apiKey
        )
        
        do {
            try await AgentScanAPIService.shared.pair(with: info)
            isPaired = true
            showManualEntry = false
            pairingSuccess = true
        } catch {
            errorMessage = "Failed to pair: \(error.localizedDescription)"
        }
    }
    
    private func unpair() {
        Task {
            try? await AgentScanAPIService.shared.unpair()
            isPaired = false
        }
    }
}

// MARK: - QR Scanner (camera-based)

struct QRScannerView: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    
    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onScan = onScan
        return vc
    }
    
    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScan: ((String) -> Void)?
    private var captureSession: AVCaptureSession?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        
        session.addInput(input)
        
        let output = AVCaptureMetadataOutput()
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.frame = view.bounds
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        
        self.captureSession = session
        
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }
    
    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue else { return }
        
        captureSession?.stopRunning()
        onScan?(value)
        dismiss(animated: true)
    }
}
