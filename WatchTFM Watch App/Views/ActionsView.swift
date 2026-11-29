//
//  ActionsView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 4/6/23.
//

import SwiftUI

struct ActionsView: View {
    @Binding var task: PictoTask
    @Binding var shouldPresentActions: Bool
    @EnvironmentObject var taskViewModel: TaskViewModel
    
    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 20) {
                actionIcon("xmark.circle.fill", color: .red)
                    .onTapGesture {
                        finish(isSuccess: false)
                        task.taskTodayDone = true
                        shouldPresentActions = false
                    }

                actionIcon("checkmark.circle.fill", color: .green)
                    .onTapGesture {
                        finish(isSuccess: true)
                        task.taskTodayDone = true
                        shouldPresentActions = false
                    }
                
            }
            
            HStack(spacing: 20) {
                
                actionIcon("questionmark.circle.fill", color: .purple)

                actionIcon("arrow.uturn.down.circle.fill", color: .gray)
                    .onTapGesture {
                        shouldPresentActions = false
                    }
            }
        }
        .navigationTitle("Acciones".uppercased())
        .padding(.top)
    }

    private func finish(isSuccess: Bool) {
        let task = task
        Task {
            await taskViewModel.finishTask(task: task, isSuccess: isSuccess)
            await taskViewModel.setTaskDone(task: task)
        }
    }

    private func actionIcon(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundColor(color)
    }
}
