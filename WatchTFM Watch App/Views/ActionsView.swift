//
//  ActionsView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 4/6/23.
//

import SwiftUI

struct ActionsView: View {
    let task: PictoTask
    @Binding var isPresented: Bool
    @EnvironmentObject var taskViewModel: TaskViewModel

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 20) {
                Button {
                    finish(isSuccess: false)
                } label: {
                    actionIcon("xmark.circle.fill", color: .red)
                }
                .accessibilityLabel("No conseguido")

                Button {
                    finish(isSuccess: true)
                } label: {
                    actionIcon("checkmark.circle.fill", color: .green)
                }
                .accessibilityLabel("Conseguido")
            }

            HStack(spacing: 20) {
                // Sin acción todavía (se implementa en el lote 6).
                Button {
                } label: {
                    actionIcon("questionmark.circle.fill", color: .purple)
                }
                .accessibilityLabel("Ayuda")

                Button {
                    isPresented = false
                } label: {
                    actionIcon("arrow.uturn.down.circle.fill", color: .gray)
                }
                .accessibilityLabel("Volver")
            }
        }
        .buttonStyle(.plain)
        .navigationTitle("Acciones".uppercased())
        .padding(.top)
    }

    private func finish(isSuccess: Bool) {
        let task = task
        Task {
            await taskViewModel.finishTask(task: task, isSuccess: isSuccess)
            await taskViewModel.setTaskDone(task: task)
        }
        isPresented = false
    }

    private func actionIcon(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundColor(color)
    }
}
