import SwiftUI
import VaporMacCore
import VaporUI

/// How the connection reads on screen, shared by every surface.
extension PoolStore {
    var isConnected: Bool {
        if case .connected = state.connection { return true }
        return false
    }

    var statusDotColor: Color {
        switch state.connection {
        case .connected: return VaporTheme.ok
        case .connecting, .reconnecting: return VaporTheme.warn
        case .disconnected: return VaporTheme.err
        }
    }

    var connectionSubtitle: String {
        let service = connectionMode.isCloudRelay ? "Cloud Relay" : "vapord"
        switch state.connection {
        case .connected:
            let readyCount = state.accounts.filter { $0.readiness.isReady }.count
            if state.accounts.isEmpty {
                return "\(service) online"
            }
            return "\(readyCount) ready · \(service) online"
        case .connecting:
            return "connecting..."
        case .reconnecting(let attempt, _):
            return "reconnecting (#\(attempt))..."
        case .disconnected:
            return "\(service) offline"
        }
    }
}
