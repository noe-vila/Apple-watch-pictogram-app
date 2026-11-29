import Foundation
@testable import WatchTFM

/// `TaskServiceProtocol` falso: captura las llamadas y guarda los callbacks para que
/// el test decida cuándo (y desde qué hilo) se disparan.
final class MockTaskService: TaskServiceProtocol {
    private(set) var savedTasks: [PictoTask] = []
    private(set) var markDoneCalls: [(task: PictoTask, onSuccess: () -> Void)] = []
    private(set) var finishCalls: [(task: PictoTask, isSuccess: Bool, onSuccess: () -> Void)] = []
    private(set) var deleteCalls: [(task: PictoTask, onSuccess: () -> Void)] = []
    private(set) var fetchCompletions: [(TaskFetchOutcome) -> Void] = []

    func save(_ task: PictoTask) {
        savedTasks.append(task)
    }

    func markDone(_ task: PictoTask, onSuccess: @escaping () -> Void) {
        markDoneCalls.append((task, onSuccess))
    }

    func finish(_ task: PictoTask, isSuccess: Bool, onSuccess: @escaping () -> Void) {
        finishCalls.append((task, isSuccess, onSuccess))
    }

    func delete(_ task: PictoTask, onSuccess: @escaping () -> Void) {
        deleteCalls.append((task, onSuccess))
    }

    func fetchTasks(completion: @escaping (TaskFetchOutcome) -> Void) {
        fetchCompletions.append(completion)
    }

    /// Entrega `outcome` a la última llamada a `fetchTasks`.
    func completeFetch(_ outcome: TaskFetchOutcome) {
        fetchCompletions.last?(outcome)
    }
}
