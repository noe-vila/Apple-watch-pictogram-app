//
//  TaskViewModel.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 23/5/23.
//

import SwiftUI


class TaskViewModel: ObservableObject {
    @Published private var taskItems: [Task] = []
    let baseURL = "https://pictowatch-95035-default-rtdb.europe-west1.firebasedatabase.app"
    var isLoading: Bool = false
    private let taskService: TaskServiceProtocol

    init(taskService: TaskServiceProtocol = FirebaseTaskService()) {
        self.taskService = taskService
        loadTasks()
    }

    func getTaskItems() -> [Task] {
        return taskItems
    }

    func getAlphabeticalTaskItems() -> [Task] {
        return taskItems.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func getTotalTasks() -> Int {
        return taskItems.count
    }

    func addTask(_ task: Task) -> String? {
        for existingTask in taskItems {
            if task.startDate <= existingTask.endDate && task.endDate >= existingTask.startDate {
                return existingTask.name
            }
        }

        if let insertIndex = taskItems.firstIndex(where: { $0.startDate > task.startDate }) {
            taskItems.insert(task, at: insertIndex)
        } else {
            taskItems.append(task)
        }

        taskService.save(task)
        return nil
    }

    func getTaskIndex(task: Task) -> Int? {
        return taskItems.firstIndex { $0 == task }
    }

    func getCurrentTask() -> Task? {
        let calendar = Calendar.current
        let currentTime = Date()
        var currentComponents = calendar.dateComponents([.hour, .minute, .second], from: currentTime)
        currentComponents.year = 2000
        currentComponents.month = 1
        currentComponents.day = 1
        let currentComponentsHMS = calendar.date(from: currentComponents)!
        let task = taskItems.first(where: { $0.startDate <= currentComponentsHMS && $0.endDate >= currentComponentsHMS })
        return task
    }

    func getNextTask() -> Task? {
        let calendar = Calendar.current
        let currentTime = Date()
        var currentComponents = calendar.dateComponents([.hour, .minute, .second], from: currentTime)
        currentComponents.year = 2000
        currentComponents.month = 1
        currentComponents.day = 1
        let currentComponentsHMS = calendar.date(byAdding: .second, value: 1, to: calendar.date(from: currentComponents)!)!
        let task = taskItems.first(where: { $0.startDate > currentComponentsHMS })
        return task
    }

    func getCurrentTaskIndex() -> Int? {
        guard let task = getCurrentTask() else { return nil }
        if let index = getTaskIndex(task: task) {
            return index
        } else {
            return nil
        }
    }

    func getNextTaskIndex() -> Int? {
        guard let task = getNextTask() else { return nil }
        if let index = getTaskIndex(task: task) {
            return index
        } else {
            return nil
        }
    }

    func setTaskDone(task: Task) {
        taskService.markDone(task) {
            if let index = self.getTaskIndex(task: task) {
                self.taskItems[index].taskTodayDone = true
            }
        }
    }

    func finishTask(task: Task, isSuccess: Bool) {
        taskService.finish(task, isSuccess: isSuccess) {
            if let index = self.getTaskIndex(task: task) {
                self.taskItems[index].taskTodayDone = true
            }
        }
    }

    func removeTask(index: Int) {
        let myTask = taskItems[index]
        taskService.delete(myTask) {
            DispatchQueue.main.async {
                self.taskItems.remove(at: index)
                print("Task with ID \(myTask.id) removed successfully.")
            }
        }
    }


    func loadTasks() {
        isLoading = true
        taskService.fetchTasks { outcome in
            switch outcome {
            case .notAuthenticated, .tokenError, .requestFailed:
                self.isLoading = false
            case .missingToken:
                // Comportamiento original: isLoading se queda a true.
                break
            case .loaded(let tasks):
                self.taskItems = tasks
                self.isLoading = false
                print("Tasks loaded successfully.")
            case .parseFailed(let error):
                self.isLoading = false
                print("Error parsing task data: \(error)")
            }
        }
    }

    func isInToday(date: Date, timeIntervalSince1970: TimeInterval) -> Bool? {
        return isTimestampInToday(date: date, timeIntervalSince1970: timeIntervalSince1970)
    }

}


func calculateTimePercentage(initial: Date, end: Date) -> Double {
    let calendar = Calendar.current

    let initialComponents = calendar.dateComponents([.hour, .minute, .second], from: initial)
    let initialTime = calendar.date(from: initialComponents)!

    let endComponents = calendar.dateComponents([.hour, .minute, .second], from: end)
    let endTime = calendar.date(from: endComponents)!

    let currentComponents = calendar.dateComponents([.hour, .minute, .second], from: Date())
    let currentTime = calendar.date(from: currentComponents)!

    let totalTimeInterval = endTime.timeIntervalSince(initialTime)
    let passedTimeInterval = currentTime.timeIntervalSince(initialTime)

    if totalTimeInterval > 0 && passedTimeInterval >= 0 {
        let percentage = passedTimeInterval / totalTimeInterval
        return min(percentage, 1.0)
    }
    return 0
}
