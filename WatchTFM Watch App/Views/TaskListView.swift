//
//  TaskListView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 1/6/23.
//

import SwiftUI
import WatchKit

struct TaskListView: View {
    @EnvironmentObject var taskViewModel: TaskViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var currentIndex: Int = 0
    @State private var initialIndex: Int = 0
    /// Última tarea actual observada: la háptica solo suena cuando cambia, nunca al aparecer.
    @State private var observedTaskID: String?

    var body: some View {
        let tasks = taskViewModel.getTaskItems()
        Group {
            if tasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.largeTitle)
                    Text("No hay tareas")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .combine)
            } else {
                TabView(selection: $currentIndex) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                        TaskView(task: task)
                            .tag(index)
                            .ignoresSafeArea(.all)
                            .opacity(index < initialIndex ? 0.5 : 1)
                    }
                }
                .edgesIgnoringSafeArea(.all)
                .tabViewStyle(.carousel)
                .animation(.default, value: currentIndex)
            }
        }
        // Cada minuto (en la entrada exacta de la línea de tiempo) se mira si ha empezado otra tarea.
        .background(
            TimelineView(.everyMinute) { context in
                Color.clear
                    .onChange(of: taskViewModel.getCurrentTask(at: context.date)?.id) { _ in
                        currentTaskChanged(at: context.date)
                    }
            }
            .accessibilityHidden(true)
        )
        .onAppear {
            observedTaskID = taskViewModel.getCurrentTask()?.id
            recalculateIndex()
        }
        .onChange(of: tasks.map(\.id)) { _ in
            recalculateIndex()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                recalculateIndex()
            }
        }
    }

    /// Con la app abierta y la pantalla activa, el inicio de una tarea vibra y lleva el carrusel a
    /// ella. En reposo (pantalla atenuada) el sistema puede adelantar entradas de la línea de
    /// tiempo, así que solo se anota; al volver a primer plano ya se recoloca el carrusel.
    private func currentTaskChanged(at date: Date) {
        let current = taskViewModel.getCurrentTask(at: date)
        let previousID = observedTaskID
        observedTaskID = current?.id
        guard scenePhase == .active, !isLuminanceReduced,
              TaskTransition.didStartNewTask(previousID: previousID, current: current, at: date) else { return }
        WKInterfaceDevice.current().play(.notification)
        recalculateIndex()
    }

    private func recalculateIndex() {
        let index = TaskListIndex.initial(current: taskViewModel.getCurrentTaskIndex(),
                                          next: taskViewModel.getNextTaskIndex(),
                                          count: taskViewModel.getTaskItems().count)
        initialIndex = index.initial
        currentIndex = index.current
    }
}
