//
//  TaskViewModel.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 23/5/23.
//

import SwiftUI


/// Error mostrable en una alerta (`.alert(item:)`).
struct TaskError: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

@MainActor
final class TaskViewModel: ObservableObject {
    enum AddTaskResult: Equatable {
        case added
        case overlaps(taskName: String)
        case invalidTimeRange
        case notFound
    }

    @Published private(set) var taskItems: [PictoTask] = []
    @Published private(set) var isLoading = false
    /// `true` cuando `taskItems` refleja una carga correcta de esta sesión (aunque esté vacía).
    /// Una carga fallida no lo activa: una lista vacía por error no es "no hay tareas".
    @Published private(set) var hasLoadedTasks = false
    @Published var error: TaskError?
    /// Tareas con `completeTask` en curso: evita registrar dos veces el mismo resultado.
    @Published private(set) var completingTaskIDs: Set<String> = []
    /// Tareas con `removeTask` en curso: evita enviar dos DELETE de la misma tarea.
    @Published private(set) var deletingTaskIDs: Set<String> = []

    /// Guardado en curso lanzado por el último `addTask`. Gancho para tests (`await vm.pendingSave?.value`).
    private(set) var pendingSave: Task<Void, Never>?
    /// Guardados en curso por id de tarea: `removeTask` espera al de su tarea para que el PUT llegue antes que el DELETE.
    private var pendingSaves: [String: Task<Void, Never>] = [:]
    /// Tareas añadidas o editadas cuyo guardado sigue en curso: una carga que termine antes conserva la versión pendiente.
    private var pendingTasks: [String: PictoTask] = [:]
    /// Identifica la última operación en curso por id para que una anterior no limpie el estado de una posterior.
    private var pendingTokens: [String: UUID] = [:]
    /// Última versión de cada tarea confirmada en el servidor, para deshacer ediciones fallidas.
    private var confirmedTasks: [String: PictoTask] = [:]
    /// Se incrementa en `reset()`: las operaciones que terminan tras cerrar sesión no publican nada.
    private var sessionEpoch = 0
    /// Cada `loadTasks` incrementa la generación; solo la carga más reciente publica datos o apaga `isLoading`.
    private var loadGeneration = 0
    /// Se incrementa tras cada cambio confirmado (guardado, borrado, registro o ayuda): una
    /// carga cuya respuesta se pidió antes de ese cambio lo desharía, así que se repite.
    private var mutationVersion = 0
    /// Intentos de `loadTasks` cuando un cambio confirmado deja obsoleta la respuesta.
    static let maxLoadAttempts = 3

    private let taskService: TaskServiceProtocol
    private let now: () -> Date
    private let syncNotifier: TaskSyncNotifying?

    /// No carga nada: la vista llama a `loadTasks()` cuando hay sesión.
    init(taskService: TaskServiceProtocol = FirebaseTaskService(),
         now: @escaping () -> Date = Date.init,
         syncNotifier: TaskSyncNotifying? = nil) {
        self.taskService = taskService
        self.now = now
        self.syncNotifier = syncNotifier
    }

    func getTaskItems() -> [PictoTask] {
        return taskItems
    }

    func getAlphabeticalTaskItems() -> [PictoTask] {
        return taskItems.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func getTotalTasks() -> Int {
        return taskItems.count
    }

    // MARK: - Carga

    func loadTasks() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer {
            if generation == loadGeneration { isLoading = false }
        }
        do {
            var tasks: [PictoTask] = []
            for _ in 0..<Self.maxLoadAttempts {
                let version = mutationVersion
                tasks = try await taskService.fetchTasks()
                // Carga cancelada (p. ej. logout) o superada por otra más reciente: no se tocan los datos.
                guard !Task.isCancelled, generation == loadGeneration else { return }
                // Respuesta pedida antes de un cambio ya confirmado: se pide otra. Tras el último
                // intento se aplica igualmente (con las altas pendientes) para no quedarse sin datos.
                if version == mutationVersion { break }
            }
            confirmedTasks = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            taskItems = mergingPendingTasks(into: tasks)
            hasLoadedTasks = true
        } catch TaskServiceError.notAuthenticated {
            guard generation == loadGeneration else { return }
            taskItems = []
            hasLoadedTasks = false
            confirmedTasks = [:]
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            self.error = TaskError(message: "No se pudieron cargar las tareas. Comprueba tu conexión.")
        }
    }

    /// Vacía el estado local (al cerrar sesión).
    func reset() {
        loadGeneration += 1  // invalida cualquier carga en curso
        sessionEpoch += 1    // y cualquier guardado, borrado o registro en curso
        isLoading = false
        hasLoadedTasks = false
        taskItems = []
        pendingTasks = [:]
        pendingSaves = [:]
        pendingTokens = [:]
        confirmedTasks = [:]
        error = nil
    }

    // MARK: - Altas, ediciones y bajas

    /// Validación local, inserción optimista ordenada por `startDate` y guardado en segundo plano;
    /// si el guardado falla, la tarea se retira y se publica `error`.
    @discardableResult
    func addTask(_ task: PictoTask) -> AddTaskResult {
        if let invalid = validateTimeSlot(start: task.startDate, end: task.endDate) {
            return invalid
        }

        Self.insertSorted(task, into: &taskItems)

        enqueuePendingSave(for: task, errorMessage: "No se pudo guardar la tarea. Se ha deshecho el cambio.") { epoch, _ in
            try await self.taskService.save(task)
            guard epoch == self.sessionEpoch else { return false }
            self.confirmedTasks[task.id] = task
            return true
        } rollback: { _ in
            self.taskItems.removeAll { $0.id == task.id }
            self.pendingTasks[task.id] = nil
        }
        return .added
    }

    /// Validación local, reemplazo optimista conservando `taskTodayDone` y `stats`, reordenado por
    /// `startDate.timeOfDay()` y PATCH en segundo plano; si falla, restaura la versión confirmada.
    @discardableResult
    func updateTask(_ edited: PictoTask) -> AddTaskResult {
        guard !deletingTaskIDs.contains(edited.id),
              let existingIndex = taskItems.firstIndex(where: { $0.id == edited.id }) else {
            return .notFound
        }
        if let invalid = validateTimeSlot(start: edited.startDate, end: edited.endDate, excludingID: edited.id) {
            return invalid
        }

        let previous = taskItems[existingIndex]
        var updated = edited
        updated.taskTodayDone = previous.taskTodayDone
        updated.stats = previous.stats

        taskItems[existingIndex] = updated
        taskItems.sort { $0.startDate.timeOfDay() < $1.startDate.timeOfDay() }

        enqueuePendingSave(for: updated, errorMessage: "No se pudo guardar el cambio. Se ha deshecho.") { epoch, previousSave in
            if let previousSave {
                await previousSave.value
                guard epoch == self.sessionEpoch, self.getTaskIndex(task: updated) != nil else { return false }
            }
            try await self.taskService.update(updated)
            guard epoch == self.sessionEpoch else { return false }
            self.confirmedTasks[updated.id] = updated
            return true
        } rollback: { isLatest in
            guard isLatest,
                  let confirmed = self.confirmedTasks[updated.id],
                  let index = self.getTaskIndex(task: updated) else { return }
            let current = self.taskItems[index]
            self.taskItems[index] = PictoTask(
                id: current.id,
                imageData: Data(base64Encoded: confirmed.imageData) ?? Data(),
                name: confirmed.name,
                startDate: confirmed.startDate,
                endDate: confirmed.endDate,
                avgColorData: Data(base64Encoded: confirmed.avgColorData) ?? Data(),
                taskTodayDone: current.taskTodayDone,
                stats: current.stats
            )
            self.taskItems.sort { $0.startDate.timeOfDay() < $1.startDate.timeOfDay() }
        }
        return .added
    }

    private func validateTimeSlot(start startDate: Date, end endDate: Date, excludingID: String? = nil) -> AddTaskResult? {
        let start = startDate.timeOfDay()
        let end = endDate.timeOfDay()
        guard end > start else { return .invalidTimeRange }

        // Solapamiento estricto: tareas contiguas (una acaba cuando empieza la otra) se permiten.
        if let conflict = taskItems.first(where: {
            $0.id != excludingID && start < $0.endDate.timeOfDay() && end > $0.startDate.timeOfDay()
        }) {
            return .overlaps(taskName: conflict.name)
        }
        return nil
    }

    /// La época se captura aquí, no dentro del `Task`, que puede empezar después de un `reset()`.
    private func enqueuePendingSave(for task: PictoTask,
                                    errorMessage: String,
                                    operation: @escaping (_ epoch: Int, _ previousSave: Task<Void, Never>?) async throws -> Bool,
                                    rollback: @escaping (_ isLatest: Bool) -> Void) {
        let epoch = sessionEpoch
        let token = UUID()
        let previousSave = pendingSaves[task.id]
        pendingTasks[task.id] = task
        pendingTokens[task.id] = token
        let save = Task {
            await self.performPendingSave(task: task,
                                          epoch: epoch,
                                          token: token,
                                          errorMessage: errorMessage,
                                          operation: { try await operation(epoch, previousSave) },
                                          rollback: rollback)
        }
        pendingSave = save
        pendingSaves[task.id] = save
    }

    private func performPendingSave(task: PictoTask,
                                    epoch: Int,
                                    token: UUID,
                                    errorMessage: String,
                                    operation: () async throws -> Bool,
                                    rollback: (_ isLatest: Bool) -> Void) async {
        defer { clearPending(id: task.id, epoch: epoch, token: token) }
        do {
            let shouldNotify = try await operation()
            guard shouldNotify, epoch == sessionEpoch else { return }
            mutationVersion += 1
            syncNotifier?.notifyTasksChanged()
        } catch TaskServiceError.taskNotFound {
            guard epoch == sessionEpoch else { return }
            handleTaskNotFound(task)
        } catch {
            guard epoch == sessionEpoch else { return }
            rollback(pendingTokens[task.id] == token)
            self.error = TaskError(message: errorMessage)
        }
    }

    private func clearPending(id: String, epoch: Int, token: UUID) {
        if epoch == sessionEpoch, pendingTokens[id] == token {
            pendingSaves[id] = nil
            pendingTasks[id] = nil
            pendingTokens[id] = nil
        }
    }

    /// Mientras está en curso, otra llamada para la misma tarea no hace nada (doble toque).
    func removeTask(_ task: PictoTask) async {
        guard !deletingTaskIDs.contains(task.id) else { return }
        deletingTaskIDs.insert(task.id)
        defer { deletingTaskIDs.remove(task.id) }

        let epoch = sessionEpoch
        // Si la tarea se acaba de crear, que su PUT llegue antes que el DELETE.
        // Si el guardado falló, la tarea ya se retiró: no hay nada que borrar y su error se conserva.
        guard await waitForPendingSave(of: task, epoch: epoch) else { return }
        do {
            try await taskService.delete(taskID: task.id)
            guard epoch == sessionEpoch else { return }
            taskItems.removeAll { $0.id == task.id }
            confirmedTasks[task.id] = nil
            mutationVersion += 1
            syncNotifier?.notifyTasksChanged()
        } catch {
            guard epoch == sessionEpoch else { return }
            self.error = TaskError(message: "No se pudo eliminar la tarea.")
        }
    }

    func isDeleting(_ task: PictoTask) -> Bool {
        deletingTaskIDs.contains(task.id)
    }

    /// Espera a todos los guardados/ediciones en curso de la tarea (incluidos los encadenados
    /// durante la espera). Devuelve `false` si se cerró sesión o la tarea ya no está en la lista.
    private func waitForPendingSave(of task: PictoTask, epoch: Int) async -> Bool {
        while let save = pendingSaves[task.id] {
            await save.value
            guard epoch == sessionEpoch else { return false }
        }
        return getTaskIndex(task: task) != nil
    }

    /// La tarea se borró en el otro dispositivo: se quita de la lista y se avisa. No se notifica
    /// al otro dispositivo (allí ya no existe), pero sí invalida las cargas en curso.
    private func handleTaskNotFound(_ task: PictoTask) {
        taskItems.removeAll { $0.id == task.id }
        confirmedTasks[task.id] = nil
        pendingTasks[task.id] = nil
        mutationVersion += 1
        self.error = TaskError(message: Self.taskNotFoundMessage)
    }

    static let taskNotFoundMessage = "Esta tarea ya no existe (se eliminó en otro dispositivo)."

    /// Resultado de una carga más las tareas añadidas o editadas cuyo guardado aún no ha terminado.
    private func mergingPendingTasks(into tasks: [PictoTask]) -> [PictoTask] {
        var merged = tasks
        let pending = pendingTasks.values.sorted { $0.startDate.timeOfDay() < $1.startDate.timeOfDay() }
        for task in pending {
            var version = task
            if let loaded = merged.first(where: { $0.id == task.id }) {
                // Edición pendiente: campos editables nuevos; "hecha hoy" y estadísticas, los del servidor.
                version.taskTodayDone = loaded.taskTodayDone
                version.stats = loaded.stats
            }
            merged.removeAll { $0.id == task.id }
            Self.insertSorted(version, into: &merged)
        }
        return merged
    }

    /// Inserta antes de la primera tarea que empieza más tarde (en hora del día).
    private static func insertSorted(_ task: PictoTask, into items: inout [PictoTask]) {
        let start = task.startDate.timeOfDay()
        if let insertIndex = items.firstIndex(where: { $0.startDate.timeOfDay() > start }) {
            items.insert(task, at: insertIndex)
        } else {
            items.append(task)
        }
    }

    // MARK: - Completar tareas

    /// Registra el resultado (hecha hoy + éxito/fallo con su progreso) en una sola petición
    /// atómica. Mientras está en curso, otra llamada para la misma tarea no hace nada.
    func completeTask(_ task: PictoTask, isSuccess: Bool) async {
        guard !completingTaskIDs.contains(task.id) else { return }
        completingTaskIDs.insert(task.id)
        defer { completingTaskIDs.remove(task.id) }

        let epoch = sessionEpoch
        guard await waitForPendingSave(of: task, epoch: epoch) else { return }
        // Un único instante para el progreso y para `lastTimeTaskDone`.
        let date = now()
        let progress = calculateTimePercentage(initial: task.startDate, end: task.endDate, now: date)
        do {
            try await taskService.complete(taskID: task.id, isSuccess: isSuccess, progress: progress, at: date)
            guard epoch == sessionEpoch else { return }
            mutationVersion += 1
            markDoneLocally(task)
            updateStats(of: task) { stats in
                if isSuccess { stats.successCount += 1 } else { stats.failedCount += 1 }
                stats.progressSamples.append(progress)
            }
            syncNotifier?.notifyTasksChanged()
        } catch TaskServiceError.taskNotFound {
            guard epoch == sessionEpoch else { return }
            handleTaskNotFound(task)
        } catch {
            guard epoch == sessionEpoch else { return }
            self.error = TaskError(message: "No se pudo registrar el resultado de la tarea.")
        }
    }

    func isCompleting(_ task: PictoTask) -> Bool {
        completingTaskIDs.contains(task.id)
    }

    /// Registra una consulta de la ayuda (pantalla de calma del reloj).
    func requestHelp(task: PictoTask) async {
        let epoch = sessionEpoch
        guard await waitForPendingSave(of: task, epoch: epoch) else { return }
        do {
            try await taskService.recordHelp(taskID: task.id, at: now())
            guard epoch == sessionEpoch else { return }
            mutationVersion += 1
            updateStats(of: task) { $0.helpCount += 1 }
            syncNotifier?.notifyTasksChanged()
        } catch TaskServiceError.taskNotFound {
            guard epoch == sessionEpoch else { return }
            handleTaskNotFound(task)
        } catch {
            guard epoch == sessionEpoch else { return }
            self.error = TaskError(message: "No se pudo registrar la ayuda.")
        }
    }

    /// Refleja en local lo que se acaba de guardar en Firebase, sin esperar a recargar.
    private func updateStats(of task: PictoTask, _ update: (inout TaskStats) -> Void) {
        if let index = getTaskIndex(task: task) {
            update(&taskItems[index].stats)
        }
    }

    private func markDoneLocally(_ task: PictoTask) {
        if let index = getTaskIndex(task: task) {
            taskItems[index].taskTodayDone = true
        }
    }

    // MARK: - Consultas

    func getTaskIndex(task: PictoTask) -> Int? {
        return taskItems.firstIndex { $0.id == task.id }
    }

    /// Tarea cuyo intervalo `[inicio, fin)` (en hora del día) contiene la hora actual.
    func getCurrentTask() -> PictoTask? {
        getCurrentTask(at: now())
    }

    /// Como `getCurrentTask()` en una fecha concreta (p. ej. la de una entrada de `TimelineView`).
    func getCurrentTask(at date: Date) -> PictoTask? {
        let current = date.timeOfDay()
        return taskItems.first { $0.startDate.timeOfDay() <= current && current < $0.endDate.timeOfDay() }
    }

    /// Primera tarea (en el orden de la lista) que empieza después de la hora actual.
    func getNextTask() -> PictoTask? {
        getNextTask(at: now())
    }

    func getNextTask(at date: Date) -> PictoTask? {
        let current = date.timeOfDay()
        return taskItems.first { $0.startDate.timeOfDay() > current }
    }

    func getCurrentTaskIndex() -> Int? {
        getCurrentTaskIndex(at: now())
    }

    /// Con la misma fecha que se usó para decidir (p. ej. la de un tic de `TimelineView`).
    func getCurrentTaskIndex(at date: Date) -> Int? {
        guard let task = getCurrentTask(at: date) else { return nil }
        return getTaskIndex(task: task)
    }

    func getNextTaskIndex() -> Int? {
        getNextTaskIndex(at: now())
    }

    func getNextTaskIndex(at date: Date) -> Int? {
        guard let task = getNextTask(at: date) else { return nil }
        return getTaskIndex(task: task)
    }

    func isInToday(date: Date, timeIntervalSince1970: TimeInterval) -> Bool {
        return isTimestampInToday(date: date, timeIntervalSince1970: timeIntervalSince1970)
    }
}


/// Fracción (0...1) del intervalo `[initial, end)` transcurrida en `now`, comparando solo la hora del día.
func calculateTimePercentage(initial: Date, end: Date, now: Date = Date()) -> Double {
    let calendar = Calendar.current

    let initialComponents = calendar.dateComponents([.hour, .minute, .second], from: initial)
    let initialTime = calendar.date(from: initialComponents)!

    let endComponents = calendar.dateComponents([.hour, .minute, .second], from: end)
    let endTime = calendar.date(from: endComponents)!

    let currentComponents = calendar.dateComponents([.hour, .minute, .second], from: now)
    let currentTime = calendar.date(from: currentComponents)!

    let totalTimeInterval = endTime.timeIntervalSince(initialTime)
    let passedTimeInterval = currentTime.timeIntervalSince(initialTime)

    if totalTimeInterval > 0 && passedTimeInterval >= 0 {
        let percentage = passedTimeInterval / totalTimeInterval
        return min(percentage, 1.0)
    }
    return 0
}
