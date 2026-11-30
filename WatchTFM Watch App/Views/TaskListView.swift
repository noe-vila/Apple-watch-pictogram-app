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
    /// Última tarea actual observada (y cuándo). Solo un tic de la línea de tiempo puede vibrar;
    /// los demás eventos la actualizan en silencio.
    @State private var observation: TaskObservation?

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
        // Cada minuto (en la entrada exacta de la línea de tiempo) se mira si ha cambiado la tarea
        // actual, con la fecha de esa entrada como único reloj.
        .background(
            TimelineView(.everyMinute) { context in
                Color.clear
                    .onChange(of: context.date) { date in
                        timelineTick(at: date)
                    }
            }
            .accessibilityHidden(true)
        )
        // Al aparecer, al cambiar la lista (p. ej. una tarea ya empezada añadida desde el iPhone)
        // o al volver a mirar la pantalla: se recoloca sin vibrar.
        .onAppear {
            observeSilently()
        }
        .onChange(of: scheduleKey(tasks)) { _ in
            observeSilently()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { observeSilently() }
        }
        .onChange(of: isLuminanceReduced) { reduced in
            if !reduced { observeSilently() }
        }
    }

    /// Ids y horarios: una tarea editada de hora cuenta como cambio de lista, no como inicio.
    private func scheduleKey(_ tasks: [PictoTask]) -> [String] {
        tasks.map { "\($0.id)|\($0.startDate.timeIntervalSince1970)|\($0.endDate.timeIntervalSince1970)" }
    }

    /// Con la app abierta y la pantalla activa, el inicio de una tarea vibra y lleva el carrusel a
    /// ella; si la tarea actual cambia de otro modo (acaba en un hueco), solo se recoloca. En
    /// reposo (pantalla atenuada) el sistema puede adelantar entradas, así que solo se anota.
    private func timelineTick(at date: Date) {
        let current = taskViewModel.getCurrentTask(at: date)
        let decision = TickDecision.decide(previous: observation, current: current, at: date,
                                           isInteractive: scenePhase == .active && !isLuminanceReduced)
        observation = TaskObservation(taskID: current?.id, date: date)
        switch decision {
        case .nothing:
            break
        case .reposition:
            recalculateIndex(at: date)
        case .repositionAndVibrate:
            WKInterfaceDevice.current().play(.notification)
            recalculateIndex(at: date)
        }
    }

    private func observeSilently(at date: Date = Date()) {
        observation = TaskObservation(taskID: taskViewModel.getCurrentTask(at: date)?.id, date: date)
        recalculateIndex(at: date)
    }

    private func recalculateIndex(at date: Date) {
        let index = TaskListIndex.initial(current: taskViewModel.getCurrentTaskIndex(at: date),
                                          next: taskViewModel.getNextTaskIndex(at: date),
                                          count: taskViewModel.getTaskItems().count)
        initialIndex = index.initial
        currentIndex = index.current
    }
}
