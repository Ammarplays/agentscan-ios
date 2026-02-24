# AgentsCan iOS Integration

Swift files to add to the AgentsCan PDF Scanner Rork project to enable the Cloud API integration.

## Files

### Models/
- **ScanRequest.swift** — Data model for scan requests from agents

### Services/
- **AgentScanAPIService.swift** — Core API client (device pairing, polling for requests, uploading results)

### Views/
- **ScanRequestsView.swift** — UI for viewing and responding to pending scan requests
- **APIPairingView.swift** — Device pairing flow (QR code + manual entry)

## Integration Steps

1. Add all files to the Xcode project
2. Add a "Requests" tab to ContentView:
   ```swift
   TabView {
       LibraryView()
           .tabItem { Label("Library", systemImage: "doc.fill") }
       ScanRequestsView()
           .tabItem { Label("Requests", systemImage: "tray.fill") }
       SettingsView()
           .tabItem { Label("Settings", systemImage: "gear") }
   }
   ```
3. Add APIPairingView to Settings
4. Register for push notifications in AppDelegate
5. Start polling on app launch when paired

## How It Works

1. User pairs device via QR code or manual API key entry
2. App polls the cloud API for pending scan requests
3. When a request arrives, user sees it in the "Requests" tab
4. User taps "Scan Now" → camera opens → scans document
5. PDF + OCR text are uploaded back to the cloud API
6. The requesting agent gets the result via webhook or polling
