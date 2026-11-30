//
//  HomeView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 24/5/23.
//

import SwiftUI

struct HomeView: View {
    @ObservedObject var taskViewModel: TaskViewModel
    @State private var showInfo = false
    @State private var taskBeingEdited: PictoTask?
    @Binding var isEditing: Bool
    @Binding var refreshHome: Bool
    
    var body: some View {
        ScrollView {
            LazyVStack {
                ForEach(taskViewModel.getTaskItems()) { task in
                    HStack {
                        if isEditing {
                            TaskItemView(task: task)
                                .opacity(0.5)
                                .animation(.default, value: isEditing)
                            Button(action: {
                                Task {
                                    await taskViewModel.removeTask(task)
                                }
                            }) {
                                Image(systemName: "trash")
                                    .foregroundColor(.red)
                            }
                            // Un segundo toque mientras se borra no envía otro DELETE.
                            .disabled(taskViewModel.isDeleting(task))
                            .accessibilityLabel("Eliminar \(task.name)")
                            .padding()
                            .frame(height: 50)
                            .transition(.scale)
                        } else {
                            Button(action: {
                                taskBeingEdited = task
                            }) {
                                TaskItemView(task: task)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(taskViewModel.isDeleting(task))
                            .accessibilityHint("Toca para editar")
                        }
                    }
                }
            }
            .animation(.default, value: refreshHome)
            // Anima altas y bajas (las filas se identifican por `id`).
            .animation(.default, value: taskViewModel.getTaskItems().map(\.id))
            .sheet(item: $taskBeingEdited) { task in
                AddView(
                    taskViewModel: taskViewModel,
                    isPresentingAddView: Binding(
                        get: { taskBeingEdited != nil },
                        set: { if !$0 { taskBeingEdited = nil } }
                    ),
                    refreshHome: $refreshHome,
                    editingTask: task
                )
            }
        }
        .padding(.bottom, 20)
        .navigationBarItems(trailing: Button(action: {
            isEditing.toggle()
        }) {
            Image(systemName: isEditing ? "checkmark.diamond.fill" : "pencil")
                .rotationEffect(.degrees(isEditing ? 360 : 0))
                .animation(.easeInOut, value: isEditing)
                .foregroundColor(Color.primary)
        }
        .accessibilityLabel(isEditing ? "Terminar edición" : "Editar"))
        .navigationBarItems(leading: Button(action: {
            showInfo.toggle()
        }) {
            Image(systemName: "info.circle.fill")
                .foregroundColor(Color.primary)
        }
        .accessibilityLabel("Información"))
        .sheet(isPresented: $showInfo) {
            AuthorView()
        }
        .onReceive(taskViewModel.objectWillChange) { _ in
            refreshHome.toggle()
        }
    }
}
