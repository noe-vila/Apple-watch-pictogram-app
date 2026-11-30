import Foundation
@testable import WatchTFM

/// `TaskServiceProtocol` falso, aislado en `MainActor` (como `TaskViewModel`), así que las
/// llamadas y su registro quedan serializados con el test. Cada operación devuelve el
/// resultado configurado; con `suspend…` a `true` la llamada se queda esperando hasta que
/// el test la libere con `resume…`, para probar intercalados.
@MainActor
final class MockTaskService: TaskServiceProtocol {
    // Resultados configurables
    var fetchResult: Result<[PictoTask], Error> = .success([])
    var saveError: Error?
    var updateError: Error?
    var completeError: Error?
    var recordHelpError: Error?
    var deleteError: Error?
    var suspendFetches = false
    var suspendSaves = false
    var suspendUpdates = false
    var suspendDeletes = false
    var suspendCompletes = false

    // Llamadas capturadas
    private(set) var fetchCallCount = 0
    private(set) var savedTasks: [PictoTask] = []
    private(set) var updatedTasks: [PictoTask] = []
    private(set) var completeCalls: [(taskID: String, isSuccess: Bool, progress: Double, date: Date)] = []
    private(set) var recordHelpCalls: [(taskID: String, date: Date)] = []
    private(set) var deletedIDs: [String] = []
    private(set) var callLog: [String] = []

    private var fetchWaiters: [CheckedContinuation<Void, Never>] = []
    private var saveWaiters: [CheckedContinuation<Void, Never>] = []
    private var updateWaiters: [CheckedContinuation<Void, Never>] = []
    private var deleteWaiters: [CheckedContinuation<Void, Never>] = []
    private var completeWaiters: [CheckedContinuation<Void, Never>] = []

    var pendingFetchCount: Int { fetchWaiters.count }
    var pendingSaveCount: Int { saveWaiters.count }
    var pendingUpdateCount: Int { updateWaiters.count }
    var pendingDeleteCount: Int { deleteWaiters.count }
    var pendingCompleteCount: Int { completeWaiters.count }

    func fetchTasks() async throws -> [PictoTask] {
        fetchCallCount += 1
        callLog.append("fetch")
        if suspendFetches { await withCheckedContinuation { fetchWaiters.append($0) } }
        return try fetchResult.get()
    }

    func save(_ task: PictoTask) async throws {
        savedTasks.append(task)
        callLog.append("save:\(task.id)")
        if suspendSaves { await withCheckedContinuation { saveWaiters.append($0) } }
        if let saveError = saveError { throw saveError }
    }

    func update(_ task: PictoTask) async throws {
        updatedTasks.append(task)
        callLog.append("update:\(task.id):\(task.name)")
        if suspendUpdates { await withCheckedContinuation { updateWaiters.append($0) } }
        if let updateError = updateError { throw updateError }
    }

    func complete(taskID: String, isSuccess: Bool, progress: Double, at date: Date) async throws {
        completeCalls.append((taskID, isSuccess, progress, date))
        callLog.append("complete:\(taskID)")
        if suspendCompletes { await withCheckedContinuation { completeWaiters.append($0) } }
        if let completeError = completeError { throw completeError }
    }

    func recordHelp(taskID: String, at date: Date) async throws {
        recordHelpCalls.append((taskID, date))
        callLog.append("recordHelp:\(taskID)")
        if let recordHelpError = recordHelpError { throw recordHelpError }
    }

    func delete(taskID: String) async throws {
        deletedIDs.append(taskID)
        callLog.append("delete:\(taskID)")
        if suspendDeletes { await withCheckedContinuation { deleteWaiters.append($0) } }
        if let deleteError = deleteError { throw deleteError }
    }

    func resumeFetches() {
        let waiters = fetchWaiters
        fetchWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Libera solo la primera carga en espera (las demás siguen suspendidas).
    func resumeFirstFetch() {
        guard !fetchWaiters.isEmpty else { return }
        fetchWaiters.removeFirst().resume()
    }

    /// Libera solo el guardado en espera más reciente (los anteriores siguen suspendidos).
    func resumeLatestSave() {
        guard !saveWaiters.isEmpty else { return }
        saveWaiters.removeLast().resume()
    }

    func resumeSaves() {
        let waiters = saveWaiters
        saveWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Libera solo la primera actualización en espera (las demás siguen suspendidas).
    func resumeFirstUpdate() {
        guard !updateWaiters.isEmpty else { return }
        updateWaiters.removeFirst().resume()
    }

    func resumeUpdates() {
        let waiters = updateWaiters
        updateWaiters = []
        waiters.forEach { $0.resume() }
    }

    func resumeCompletes() {
        let waiters = completeWaiters
        completeWaiters = []
        waiters.forEach { $0.resume() }
    }

    func resumeDeletes() {
        let waiters = deleteWaiters
        deleteWaiters = []
        waiters.forEach { $0.resume() }
    }
}
