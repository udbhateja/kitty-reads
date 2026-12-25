import Network
import Observation

/// Is the phone online? Used for the "No internet" note strips.
@MainActor
protocol NetworkStatus: AnyObject {
    var isOnline: Bool { get }
}

/// Start it once at the root of the app:
///
///   .task { await networkMonitor.watch() }
///
/// It stops by itself when that view goes away.
@MainActor
@Observable
final class NetworkMonitor: NetworkStatus {
    private(set) var isOnline = true

    func watch() async {
        for await path in NWPathMonitor() {
            isOnline = path.status == .satisfied
        }
    }
}

/// For previews and tests.
@MainActor
@Observable
final class FakeNetworkStatus: NetworkStatus {
    var isOnline: Bool

    init(isOnline: Bool = true) {
        self.isOnline = isOnline
    }
}
