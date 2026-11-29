//
//  TaskReminders.swift
//  WatchTFM
//
//  Avisos locales al empezar cada tarea. Solo el reloj los programa (es el dispositivo de la
//  persona); el archivo se comparte con iOS para que los tests lo cubran.
//

import Foundation
import UserNotifications

/// Lo mínimo de `UNUserNotificationCenter` que usan los avisos; los tests lo sustituyen.
/// Aislado en `MainActor`, como `TaskReminderScheduler`, su único cliente.
@MainActor
protocol NotificationScheduling {
    func requestAuthorization() async -> Bool
    func pendingRequestIdentifiers() async -> [String]
    /// Con un identificador ya pendiente, el sistema sustituye la petición anterior.
    func add(_ request: UNNotificationRequest) async throws
    func removePendingRequests(withIdentifiers ids: [String])
}

final class SystemNotificationScheduler: NotificationScheduling {
    private let center: UNUserNotificationCenter

    /// `nonisolated` para poder usarlo como valor por defecto de `TaskReminderScheduler.init`.
    nonisolated init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingRequestIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func removePendingRequests(withIdentifiers ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

/// Qué avisos deben estar programados para una lista de tareas (puro).
enum ReminderPlan {
    static let identifierPrefix = "pictowatch.task-start."
    static let threadIdentifier = "pictowatch.tasks"
    static let taskIDKey = "taskID"
    /// Límite del sistema de notificaciones locales pendientes por app.
    static let maxRequests = 64

    static func identifier(forTaskID id: String) -> String {
        identifierPrefix + id
    }

    /// Solo se tocan los identificadores propios, nunca los de otras partes de la app.
    static func isReminderIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix(identifierPrefix)
    }

    /// Un aviso diario (repetido) por tarea a su hora de inicio, ordenados por hora del día
    /// (empate: orden de la lista) y limitados a `maxRequests`. Un id repetido cuenta una vez.
    static func requests(for tasks: [PictoTask], calendar: Calendar = .current) -> [UNNotificationRequest] {
        var seen = Set<String>()
        let unique = tasks.filter { seen.insert($0.id).inserted }
        let sorted = unique.enumerated().sorted { lhs, rhs in
            let l = lhs.element.startDate.timeOfDay(calendar: calendar)
            let r = rhs.element.startDate.timeOfDay(calendar: calendar)
            return l != r ? l < r : lhs.offset < rhs.offset
        }
        return sorted.prefix(maxRequests).map { request(for: $0.element, calendar: calendar) }
    }

    static func body(for task: PictoTask) -> String {
        let formatter = DateFormatter.hourMinute
        return "Es la hora de \(task.name) (\(formatter.string(from: task.startDate)) – \(formatter.string(from: task.endDate)))"
    }

    private static func request(for task: PictoTask, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = task.name
        content.body = body(for: task)
        content.sound = .default
        content.threadIdentifier = threadIdentifier
        content.userInfo = [taskIDKey: task.id]

        let components = calendar.dateComponents([.hour, .minute], from: task.startDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        return UNNotificationRequest(identifier: identifier(forTaskID: task.id), content: content, trigger: trigger)
    }
}

/// Mantiene los avisos pendientes al día con la lista de tareas. Las operaciones se ejecutan
/// en orden de llamada (una no empieza hasta que acaba la anterior), así que un `clearAll`
/// del logout nunca queda por delante de un `sync` previo que aún está añadiendo avisos.
@MainActor
final class TaskReminderScheduler: ObservableObject {
    private let center: NotificationScheduling
    /// Solo se recuerda el permiso concedido: si se deniega, el siguiente `sync` vuelve a
    /// consultarlo (sin diálogo), por si se ha activado después en Ajustes.
    private var isAuthorized = false
    private var lastOperation: Task<Void, Never>?

    init(center: NotificationScheduling = SystemNotificationScheduler()) {
        self.center = center
    }

    /// Deja programado exactamente un aviso por tarea (hasta `ReminderPlan.maxRequests`).
    func sync(with tasks: [PictoTask]) async {
        await enqueue { [self] in await self.performSync(tasks) }
    }

    /// Retira todos los avisos propios (logout).
    func clearAll() async {
        await enqueue { [self] in await self.performClearAll() }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = lastOperation
        let current = Task { @MainActor in
            await previous?.value
            await operation()
        }
        lastOperation = current
        await current.value
    }

    private func performSync(_ tasks: [PictoTask]) async {
        if !isAuthorized {
            isAuthorized = await center.requestAuthorization()
        }
        guard isAuthorized else { return }

        let desired = ReminderPlan.requests(for: tasks)
        let desiredIDs = Set(desired.map(\.identifier))
        let stale = await center.pendingRequestIdentifiers().filter {
            ReminderPlan.isReminderIdentifier($0) && !desiredIDs.contains($0)
        }
        if !stale.isEmpty {
            center.removePendingRequests(withIdentifiers: stale)
        }
        // Los deseados se vuelven a añadir sin retirarlos antes: `add` con el mismo
        // identificador sustituye la petición (nombre u hora cambiados), sin un hueco en
        // el que el aviso no exista.
        for request in desired {
            do {
                try await center.add(request)
            } catch {
                print("No se pudo programar el aviso \(request.identifier): \(error)")
            }
        }
    }

    private func performClearAll() async {
        let ours = await center.pendingRequestIdentifiers().filter(ReminderPlan.isReminderIdentifier)
        if !ours.isEmpty {
            center.removePendingRequests(withIdentifiers: ours)
        }
    }
}

/// Decide si el reloj debe avisar (háptica) de que ha empezado otra tarea con la app abierta.
enum TaskTransition {
    /// Margen tras la hora de inicio en el que el cambio cuenta como "acaba de empezar".
    static let startTolerance: TimeInterval = 90

    /// `true` si la tarea actual es otra distinta de `previousID` y empezó hace menos de
    /// `tolerance` en `date` (hora del día). Así no avisa si la tarea actual cambia porque se
    /// editó la lista, ni al volver a la app mucho después de que empezara (ya avisó la notificación).
    static func didStartNewTask(previousID: String?, current: PictoTask?, at date: Date,
                                tolerance: TimeInterval = startTolerance,
                                calendar: Calendar = .current) -> Bool {
        guard let current = current, current.id != previousID else { return false }
        let elapsed = date.timeOfDay(calendar: calendar)
            .timeIntervalSince(current.startDate.timeOfDay(calendar: calendar))
        return elapsed >= 0 && elapsed < tolerance
    }
}
