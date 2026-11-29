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
                        taskViewModel.finishTask(task: task, isSuccess: false)
                        taskViewModel.setTaskDone(task: task)
                        task.taskTodayDone = true
                        shouldPresentActions = false
                    }

                actionIcon("checkmark.circle.fill", color: .green)
                    .onTapGesture {
                        taskViewModel.finishTask(task: task, isSuccess: true)
                        taskViewModel.setTaskDone(task: task)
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

    private func actionIcon(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundColor(color)
    }
}
