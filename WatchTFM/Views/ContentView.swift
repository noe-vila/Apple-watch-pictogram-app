//
//  ContentView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 21/5/23.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var taskViewModel = TaskViewModel(syncNotifier: WatchConnectivityManager.shared)
    @StateObject private var loginViewModel = LoginViewModel()
    @StateObject private var searchViewModel = SearchViewModel()
    @State private var isEditing = false
    @State private var selectedTab: AppTab = .home
    @State private var isPresentingAddView = false
    @State private var refreshHome: Bool = false
    @State private var pendingPictogram: PictogramResult?
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        NavigationView {
            if loginViewModel.isLoggedIn {
                VStack {
                    if selectedTab == .home || selectedTab == .add {
                        HomeView(taskViewModel: taskViewModel, isEditing: $isEditing, refreshHome: $refreshHome)
                            .animation(.default, value: isEditing)
                    } else if selectedTab == .search {
                        SearchView(viewModel: searchViewModel, onImageSelected: { result in
                            pendingPictogram = result
                            selectedTab = .add
                        })
                    } else if selectedTab == .profile {
                        ProfileView(viewModel: loginViewModel, taskViewModel: taskViewModel)
                            .onAppear {
                                loginViewModel.profileLogout()
                            }
                    } else {
                        Spacer()
                    }
                    NavigationBarView(selectedTab: $selectedTab)
                        .opacity(isEditing ? 0.5 : 1.0)
                        .animation(.default, value: isEditing)
                        .disabled(isEditing)
                }
                .environmentObject(taskViewModel)
                .navigationBarHidden(false)
                .sheet(isPresented: $isPresentingAddView, onDismiss: {
                    pendingPictogram = nil
                    selectedTab = .home
                }) {
                    AddView(taskViewModel: taskViewModel,
                            isPresentingAddView: $isPresentingAddView,
                            refreshHome: $refreshHome,
                            initialPictogram: pendingPictogram)
                }
                .onChange(of: selectedTab) { newTab in
                    isPresentingAddView = newTab == .add
                }
                .onAppear(){
                    refreshHome.toggle()
                }
            } else {
                LoginView(viewModel: loginViewModel)
                    .navigationBarHidden(false)
            }
        }
        // Sin columna lateral vacía en iPad.
        .navigationViewStyle(.stack)
        .task(id: loginViewModel.isLoggedIn) {
            if loginViewModel.isLoggedIn {
                await taskViewModel.loadTasks()
            } else {
                taskViewModel.reset()
                // Al volver a entrar, la app abre en Inicio y no en la pestaña de perfil bloqueada.
                selectedTab = .home
            }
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

    /// Una carga ya en curso (p. ej. la del arranque) sirve igual: no se lanza otra.
    private func refreshTasksIfIdle() {
        guard loginViewModel.isLoggedIn, !taskViewModel.isLoading else { return }
        Task { await taskViewModel.loadTasks() }
    }
}


struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
