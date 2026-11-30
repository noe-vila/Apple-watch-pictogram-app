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
    /// Tareas añadidas cuyo guardado sigue en curso: una carga que termine antes no las pierde.
    private var pendingTasks: [String: PictoTask] = [:]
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
            taskItems = mergingPendingTasks(into: tasks)
            hasLoadedTasks = true
        } catch TaskServiceError.notAuthenticated {
            guard generation == loadGeneration else { return }
            taskItems = []
            hasLoadedTasks = false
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
        error = nil
    }

    // MARK: - Altas y bajas

    /// Validación local, inserción optimista ordenada por `startDate` y guardado en segundo plano;
    /// si el guardado falla, la tarea se retira y se publica `error`.
    @discardableResult
    func addTask(_ task: PictoTask) -> AddTaskResult {
        let start = task.startDate.timeOfDay()
        let end = task.endDate.timeOfDay()
        guard end > start else { return .invalidTimeRange }

        // Solapamiento estricto: tareas contiguas (una acaba cuando empieza la otra) se permiten.
        if let conflict = taskItems.first(where: { start < $0.endDate.timeOfDay() && end > $0.startDate.timeOfDay() }) {
            return .overlaps(taskName: conflict.name)
        }

        Self.insertSorted(task, into: &taskItems)

        // La época se captura aquí, no dentro del `Task`, que puede empezar después de un `reset()`.
        let epoch = sessionEpoch
        pendingTasks[task.id] = task
        let save = Task { await self.persist(task, epoch: epoch) }
        pendingSave = save
        pendingSaves[task.id] = save
        return .added
    }

    private func persist(_ task: PictoTask, epoch: Int) async {
        defer {
            pendingSaves[task.id] = nil
            pendingTasks[task.id] = nil
        }
        do {
            try await taskService.save(task)
            guard epoch == sessionEpoch else { return }
            mutationVersion += 1
            syncNotifier?.notifyTasksChanged()
        } catch {
            guard epoch == sessionEpoch else { return }
            taskItems.removeAll { $0.id == task.id }
            self.error = TaskError(message: "No se pudo guardar la tarea. Se ha deshecho el cambio.")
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

    /// Espera al guardado en curso de la tarea, si lo hay. Devuelve `false` si entretanto se
    /// cerró sesión o el guardado falló (la tarea ya no está en la lista).
    private func waitForPendingSave(of task: PictoTask, epoch: Int) async -> Bool {
        guard let save = pendingSaves[task.id] else { return true }
        await save.value
        return epoch == sessionEpoch && getTaskIndex(task: task) != nil
    }

    /// La tarea se borró en el otro dispositivo: se quita de la lista y se avisa. No se notifica
    /// al otro dispositivo (allí ya no existe), pero sí invalida las cargas en curso.
    private func handleTaskNotFound(_ task: PictoTask) {
        taskItems.removeAll { $0.id == task.id }
        mutationVersion += 1
        self.error = TaskError(message: Self.taskNotFoundMessage)
    }

    static let taskNotFoundMessage = "Esta tarea ya no existe (se eliminó en otro dispositivo)."

    /// Resultado de una carga más las tareas añadidas cuyo guardado aún no ha terminado.
    private func mergingPendingTasks(into tasks: [PictoTask]) -> [PictoTask] {
        var merged = tasks
        let loadedIDs = Set(tasks.map(\.id))
        let missing = pendingTasks.values
            .filter { !loadedIDs.contains($0.id) }
            .sorted { $0.startDate.timeOfDay() < $1.startDate.timeOfDay() }
        for task in missing {
            Self.insertSorted(task, into: &merged)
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
