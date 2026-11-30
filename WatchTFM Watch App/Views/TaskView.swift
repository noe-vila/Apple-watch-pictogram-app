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
            // Con VoiceOver la pulsación larga no es practicable: acción equivalente,
            // ofrecida solo cuando de verdad abre las acciones.
            .accessibilityActions {
                if canPresentActions {
                    Button("Acciones") {
                        presentActionsIfAllowed()
                    }
                }
            }
            .sheet(isPresented: $shouldPresentActions) {
                NavigationStack {
                    ActionsView(task: task, isPresented: $shouldPresentActions)
                }
            }
    }

    /// Solo la tarea en curso (comparada por id), si aún no se ha registrado hoy y si no hay
    /// un registro de su resultado en curso.
    private var canPresentActions: Bool {
        task.id == taskViewModel.getCurrentTask()?.id
            && !task.taskTodayDone
            && !taskViewModel.isCompleting(task)
    }

    private func presentActionsIfAllowed() {
        if canPresentActions {
            shouldPresentActions = true
        }
    }
}
