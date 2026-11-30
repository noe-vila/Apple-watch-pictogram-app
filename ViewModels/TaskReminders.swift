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
    /// Estado actual del permiso; se consulta en cada `sync` (puede cambiar en Ajustes).
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestAuthorization() async -> Bool
    func pendingRequestIdentifiers() async -> [String]
    func deliveredRequestIdentifiers() async -> [String]
    /// Con un identificador ya pendiente, el sistema sustituye la petición anterior.
    func add(_ request: UNNotificationRequest) async throws
    func removePendingRequests(withIdentifiers ids: [String])
    func removeDelivered(withIdentifiers ids: [String])
}

final class SystemNotificationScheduler: NotificationScheduling {
    private let center: UNUserNotificationCenter

    /// `nonisolated` para poder usarlo como valor por defecto de `TaskReminderScheduler.init`.
    nonisolated init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingRequestIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func deliveredRequestIdentifiers() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func removePendingRequests(withIdentifiers ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func removeDelivered(withIdentifiers ids: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: ids)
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
    /// (empate: orden de la lista) y limitados a `limit` (por defecto `maxRequests`; menos si otras
    /// partes de la app ya ocupan parte del cupo). Un id repetido cuenta una vez.
    static func requests(for tasks: [PictoTask], limit: Int = maxRequests,
                         calendar: Calendar = .current) -> [UNNotificationRequest] {
        var seen = Set<String>()
        let unique = tasks.filter { seen.insert($0.id).inserted }
        let sorted = unique.enumerated().sorted { lhs, rhs in
            let l = lhs.element.startDate.timeOfDay(calendar: calendar)
            let r = rhs.element.startDate.timeOfDay(calendar: calendar)
            return l != r ? l < r : lhs.offset < rhs.offset
        }
        return sorted.prefix(max(0, limit)).map { request(for: $0.element, calendar: calendar) }
    }

    /// Cómo se presenta un aviso que llega con la app en primer plano. Activa, el reloj ya vibra
    /// y salta a la tarea (`TickDecision`): solo se deja en el centro de notificaciones, sin
    /// banner ni sonido, para no avisar dos veces. Sin estar activa, se presenta como siempre.
    static func foregroundPresentation(appIsActive: Bool) -> UNNotificationPresentationOptions {
        appIsActive ? [.list] : [.banner, .list, .sound]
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

/// Mantiene los avisos pendientes al día con la lista de tareas. Las operaciones se encolan en
/// el momento de la llamada (síncrono, en `MainActor`) y se ejecutan en ese orden, una tras
/// otra: el orden de ejecución es el de los eventos que las piden, así que un `clearAll` del
/// logout nunca queda por delante de un `sync` pedido antes.
@MainActor
final class TaskReminderScheduler: ObservableObject {
    private let center: NotificationScheduling
    private var lastOperation: Task<Void, Never>?

    init(center: NotificationScheduling = SystemNotificationScheduler()) {
        self.center = center
    }

    /// Encola dejar programado exactamente un aviso por tarea (dentro del cupo del sistema).
    /// Devuelve la operación encolada, por si se quiere esperar.
    @discardableResult
    func requestSync(with tasks: [PictoTask]) -> Task<Void, Never> {
        enqueue { [self] in await self.performSync(tasks) }
    }

    /// Encola retirar todos los avisos propios, pendientes y ya entregados (logout).
    @discardableResult
    func requestClearAll() -> Task<Void, Never> {
        enqueue { [self] in await self.performClearAll() }
    }

    func sync(with tasks: [PictoTask]) async {
        await requestSync(with: tasks).value
    }

    func clearAll() async {
        await requestClearAll().value
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = lastOperation
        let current = Task { @MainActor in
            await previous?.value
            await operation()
        }
        lastOperation = current
        return current
    }

    private func performSync(_ tasks: [PictoTask]) async {
        // Sin tareas no hace falta permiso: solo se retiran los propios, sin pedir nada.
        guard !tasks.isEmpty else {
            await removeOurPending()
            return
        }
        // El permiso se consulta cada vez: si se retira en Ajustes, se deja de programar.
        switch await center.authorizationStatus() {
        case .notDetermined:
            guard await center.requestAuthorization() else {
                await removeOurPending()
                return
            }
        case .denied:
            await removeOurPending()
            return
        default:
            break  // authorized, provisional (y ephemeral en iOS)
        }

        let pending = await center.pendingRequestIdentifiers()
        let foreignCount = pending.filter { !ReminderPlan.isReminderIdentifier($0) }.count
        let desired = ReminderPlan.requests(for: tasks, limit: max(0, ReminderPlan.maxRequests - foreignCount))
        let desiredIDs = Set(desired.map(\.identifier))
        let stale = pending.filter { ReminderPlan.isReminderIdentifier($0) && !desiredIDs.contains($0) }
        if !stale.isEmpty {
            center.removePendingRequests(withIdentifiers: stale)
        }
        // Los deseados se vuelven a añadir sin retirarlos antes: `add` con el mismo
        // identificador sustituye la petición (nombre u hora cambiados), sin un hueco en
        // el que el aviso no exista. Un fallo no impide añadir los demás.
        for request in desired {
            do {
                try await center.add(request)
            } catch {
                print("No se pudo programar el aviso \(request.identifier): \(error)")
            }
        }
    }

    private func removeOurPending() async {
        let ours = await center.pendingRequestIdentifiers().filter(ReminderPlan.isReminderIdentifier)
        if !ours.isEmpty {
            center.removePendingRequests(withIdentifiers: ours)
        }
    }

    private func performClearAll() async {
        await removeOurPending()
        let delivered = await center.deliveredRequestIdentifiers().filter(ReminderPlan.isReminderIdentifier)
        if !delivered.isEmpty {
            center.removeDelivered(withIdentifiers: delivered)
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

/// Lo último observado de la tarea actual: cuál era y cuándo se miró.
struct TaskObservation: Equatable {
    let taskID: String?
    let date: Date
}

/// Qué hace el carrusel del reloj en cada entrada (tic) de la línea de tiempo. Solo un tic
/// (el paso del tiempo) puede vibrar; los cambios de lista, la aparición y la vuelta a primer
/// plano se anotan en silencio fuera de aquí.
enum TickDecision: Equatable {
    case nothing
    /// La tarea actual ha cambiado (también a ninguna, al acabar en un hueco): recolocar.
    case reposition
    /// Además acaba de empezar una tarea nueva, vista en directo: vibrar.
    case repositionAndVibrate

    /// Separación máxima entre la observación anterior y este tic para considerarlo seguido
    /// (dos entradas de `.everyMinute` más margen). Si la anterior es más vieja (la app estaba en
    /// segundo plano), el cambio no se ha visto en directo y no vibra.
    static let maxObservationGap: TimeInterval = 120

    /// - Parameter isInteractive: app activa y pantalla sin atenuar. Si no, no se hace nada (el
    ///   sistema puede adelantar entradas en reposo); se recoloca al volver.
    static func decide(previous: TaskObservation?, current: PictoTask?, at date: Date,
                       isInteractive: Bool,
                       tolerance: TimeInterval = TaskTransition.startTolerance,
                       calendar: Calendar = .current) -> TickDecision {
        guard isInteractive else { return .nothing }
        guard let previous = previous else { return .reposition }
        guard previous.taskID != current?.id else { return .nothing }
        let gap = date.timeIntervalSince(previous.date)
        let seenLive = gap >= 0 && gap <= maxObservationGap
        if seenLive, TaskTransition.didStartNewTask(previousID: previous.taskID, current: current, at: date,
                                                    tolerance: tolerance, calendar: calendar) {
            return .repositionAndVibrate
        }
        return .reposition
    }
}
