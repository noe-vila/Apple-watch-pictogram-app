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
    
    var body: some View {
        Group {
            if loginViewModel.isLoggedIn {
                if taskViewModel.isLoading {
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
    }
}
