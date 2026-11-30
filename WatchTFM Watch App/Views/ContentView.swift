//
//  ContentView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var loginViewModel = LoginViewModel()
    @EnvironmentObject var taskViewModel: TaskViewModel
    @EnvironmentObject var reminderScheduler: TaskReminderScheduler
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        Group {
            if loginViewModel.isLoggedIn {
                // Las recargas con datos ya presentes (p. ej. sync desde el iPhone) no muestran spinner
                // ni reinician el carrusel.
                if taskViewModel.isLoading && taskViewModel.getTaskItems().isEmpty {
                    ProgressView()
                } else {
                    TaskListView()
                }
            } else {
                LoginView(viewModel: loginViewModel)
            }
        }
        .task(id: loginViewModel.isLoggedIn) {
            if loginViewModel.isLoggedIn {
                await taskViewModel.loadTasks()
            } else {
                taskViewModel.reset()
                // También al arrancar sin sesión (restos de una sesión anterior).
                reminderScheduler.requestClearAll()
            }
        }
        // El logout se encola en el mismo evento (síncrono), detrás de cualquier `sync` pedido
        // antes: no puede quedar por delante y dejar programados los avisos de la sesión cerrada.
        .onChange(of: loginViewModel.isLoggedIn) { loggedIn in
            if !loggedIn { reminderScheduler.requestClearAll() }
        }
        // Avisos de inicio: se reprograman cuando cambia algo que afecta a ellos (alta, baja,
        // nombre u horario), también tras la primera carga aunque venga vacía. Mientras no haya
        // una carga correcta (`nil`, p. ej. sin conexión) se conservan los avisos ya programados.
        .onChange(of: reminderKey) { key in
            guard key != nil, loginViewModel.isLoggedIn else { return }
            reminderScheduler.requestSync(with: taskViewModel.getTaskItems())
        }
        .alert(item: $taskViewModel.error) { error in
            Alert(title: Text("Error"),
                  message: Text(error.message),
                  dismissButton: .default(Text("OK")))
        }
        .onReceive(WatchConnectivityManager.shared.tasksChanged) { _ in
            if loginViewModel.isLoggedIn {
                Task { await taskViewModel.loadTasks() }
            }
        }
        // "Hecha hoy" se calcula al cargar: se recarga al volver a primer plano y al cambiar de
        // día, por si la app sigue viva desde ayer. Sin spinner (las tareas siguen en pantalla).
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshTasksIfIdle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                    .receive(on: DispatchQueue.main)) { _ in
            refreshTasksIfIdle()
        }
    }

    private var reminderKey: [String]? {
        guard taskViewModel.hasLoadedTasks else { return nil }
        return taskViewModel.getTaskItems().map {
            "\($0.id)|\($0.name)|\($0.startDate.timeIntervalSince1970)|\($0.endDate.timeIntervalSince1970)"
        }
    }

    /// Una carga ya en curso (p. ej. la del arranque) sirve igual: no se lanza otra.
    private func refreshTasksIfIdle() {
        guard loginViewModel.isLoggedIn, !taskViewModel.isLoading else { return }
        Task { await taskViewModel.loadTasks() }
    }
}
