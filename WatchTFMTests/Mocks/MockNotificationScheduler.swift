import Foundation
import UserNotifications
@testable import WatchTFM

/// `NotificationScheduling` en memoria: imita al sistema (un `add` con un identificador ya
/// pendiente lo sustituye) y registra las llamadas.
@MainActor
final class MockNotificationScheduler: NotificationScheduling {
    var grantsAuthorization = true
    var addError: Error?
    /// Con `true`, `requestAuthorization` espera a `resumeAuthorization()` (para probar intercalados).
    var suspendAuthorization = false
    private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []
    var pendingAuthorizationCount: Int { authorizationWaiters.count }

    private(set) var authorizationRequestCount = 0
    private(set) var addedRequests: [UNNotificationRequest] = []
    private(set) var removedIdentifiers: [[String]] = []
    /// Peticiones pendientes por identificador (las de otras partes de la app incluidas).
    private(set) var pending: [String: UNNotificationRequest] = [:]

    var pendingIdentifiers: Set<String> { Set(pending.keys) }

    /// Simula una petición pendiente ajena a los avisos de tareas.
    func addForeignRequest(identifier: String) {
        pending[identifier] = UNNotificationRequest(identifier: identifier,
                                                    content: UNMutableNotificationContent(),
                                                    trigger: nil)
    }

    func requestAuthorization() async -> Bool {
        authorizationRequestCount += 1
        if suspendAuthorization { await withCheckedContinuation { authorizationWaiters.append($0) } }
        return grantsAuthorization
    }

    func resumeAuthorization() {
        let waiters = authorizationWaiters
        authorizationWaiters = []
        waiters.forEach { $0.resume() }
    }

    func pendingRequestIdentifiers() async -> [String] {
        Array(pending.keys)
    }

    func add(_ request: UNNotificationRequest) async throws {
        if let addError = addError { throw addError }
        addedRequests.append(request)
        pending[request.identifier] = request
    }

    func removePendingRequests(withIdentifiers ids: [String]) {
        removedIdentifiers.append(ids)
        ids.forEach { pending[$0] = nil }
    }
}
