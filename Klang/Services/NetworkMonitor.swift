import Foundation
import Network

/// Real-time iOS network connectivity monitor (`NWPathMonitor`) for subway/elevator dropouts.
@MainActor
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var isConnected: Bool = true
    @Published private(set) var isExpensive: Bool = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "dev.hangbaaaae.klang.netmonitor", qos: .utility)
    private var wasOffline: Bool = false

    var onReconnectHandlers: [() -> Void] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let expensive = path.isExpensive
            Task { @MainActor [weak self] in
                guard let self else { return }
                let reconnected = self.wasOffline && online
                self.isConnected = online
                self.isExpensive = expensive
                self.wasOffline = !online
                if reconnected {
                    ToastManager.shared.show("네트워크가 다시 연결되었습니다", icon: "wifi")
                    for handler in self.onReconnectHandlers {
                        handler()
                    }
                }
            }
        }
        monitor.start(queue: queue)
    }

    func registerReconnectHandler(_ handler: @escaping () -> Void) {
        onReconnectHandlers.append(handler)
    }
}
