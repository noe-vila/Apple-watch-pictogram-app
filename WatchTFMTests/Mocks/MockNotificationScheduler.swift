import Foundation
import UserNotifications
@testable import WatchTFM

/// `NotificationScheduling` en memoria: imita al sistema (un `add` con un identificador ya
/// pendiente lo sustituye; el permiso solo se pide de verdad en `.notDetermined`) y registra
/// las llamadas.
@MainActor
final class MockNotificationScheduler: NotificationScheduling {
    /// Estado del permiso, como en Ajustes. Cambiarlo simula que el usuario lo concede o retira.
    var status: UNAuthorizationStatus = .authorized
    /// Respuesta del usuario al diálogo de permiso (`requestAuthorization` con `.notDetermined`).
    var grantsAuthorization = true
    /// Con `true`, el diálogo se cierra sin responder: devuelve `false` y sigue `.notDetermined`.
    var dismissesPrompt = false
    /// `add` falla solo para estos identificadores (el resto se añade).
    var failingIdentifiers: Set<String> = []
    /// Con `true`, `requestAuthorization` espera a `resumeAuthorization()` (para probar intercalados).
    var suspendAuthorization = false
    private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []
    var pendingAuthorizationCount: Int { authorizationWaiters.count }

    private(set) var authorizationRequestCount = 0
    private(set) var addedRequests: [UNNotificationRequest] = []
    private(set) var removedIdentifiers: [[String]] = []
    private(set) var removedDeliveredIdentifiers: [[String]] = []
    /// Orden de las llamadas que cambian el estado ("add:<id>", "remove", "removeDelivered").
    private(set) var log: [String] = []
    /// Peticiones pendientes por identificador (las de otras partes de la app incluidas).
    private(set) var pending: [String: UNNotificationRequest] = [:]
    /// Identificadores de notificaciones ya entregadas (en el centro de notificaciones).
    var delivered: Set<String> = []

    var pendingIdentifiers: Set<String> { Set(pending.keys) }

    /// Simula una petición pendiente ajena a los avisos de tareas.
    func addForeignRequest(identifier: String) {
        pending[identifier] = UNNotificationRequest(identifier: identifier,
                                                    content: UNMutableNotificationContent(),
                                                    trigger: nil)
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization() async -> Bool {
        authorizationRequestCount += 1
        if suspendAuthorization { await withCheckedContinuation { authorizationWaiters.append($0) } }
        // Como el sistema: el diálogo solo aparece una vez; luego devuelve lo ya decidido.
        if status == .notDetermined {
            if dismissesPrompt { return false }
            status = grantsAuthorization ? .authorized : .denied
        }
        return status == .authorized
    }

    func resumeAuthorization() {
        let waiters = authorizationWaiters
        authorizationWaiters = []
        waiters.forEach { $0.resume() }
    }

    func pendingRequestIdentifiers() async -> [String] {
        Array(pending.keys)
    }

    func deliveredRequestIdentifiers() async -> [String] {
        Array(delivered)
    }

    func add(_ request: UNNotificationRequest) async throws {
        if failingIdentifiers.contains(request.identifier) {
            throw NSError(domain: "MockNotificationScheduler", code: 1)
        }
        log.append("add:\(request.identifier)")
        addedRequests.append(request)
        pending[request.identifier] = request
    }

    func removePendingRequests(withIdentifiers ids: [String]) {
        log.append("remove")
        removedIdentifiers.append(ids)
        ids.forEach { pending[$0] = nil }
    }

    func removeDelivered(withIdentifiers ids: [String]) {
        log.append("removeDelivered")
        removedDeliveredIdentifiers.append(ids)
        ids.forEach { delivered.remove($0) }
    }
}
