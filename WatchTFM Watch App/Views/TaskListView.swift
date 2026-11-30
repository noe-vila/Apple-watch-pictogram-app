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
    @State private var currentIndex: Int = 0
    @State private var initialIndex: Int = 0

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
        .onAppear {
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

    private func recalculateIndex() {
        let index = TaskListIndex.initial(current: taskViewModel.getCurrentTaskIndex(),
                                          next: taskViewModel.getNextTaskIndex(),
                                          count: taskViewModel.getTaskItems().count)
        initialIndex = index.initial
        currentIndex = index.current
    }
}
