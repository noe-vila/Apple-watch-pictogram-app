//
//  TaskView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 27/5/23.
//

import SwiftUI

struct TaskView: View {
    let task: PictoTask
    @State private var shouldPresentActions = false
    @EnvironmentObject var taskViewModel: TaskViewModel

    var body: some View {
        TaskRoundedView(task: task)
            .onLongPressGesture(minimumDuration: 1) {
                presentActionsIfAllowed()
            }
            // Con VoiceOver la pulsación larga no es practicable: acción equivalente.
            .accessibilityAction(named: "Acciones") {
                presentActionsIfAllowed()
            }
            .sheet(isPresented: $shouldPresentActions) {
                NavigationStack {
                    ActionsView(task: task, isPresented: $shouldPresentActions)
                }
            }
    }

    /// Solo la tarea en curso (comparada por id) y si aún no se ha registrado hoy.
    private func presentActionsIfAllowed() {
        if task.id == taskViewModel.getCurrentTask()?.id && !task.taskTodayDone {
            shouldPresentActions = true
        }
    }
}
