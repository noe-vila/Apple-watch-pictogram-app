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
    @State private var showHelp = false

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
                // Pantalla de calma encima de esta: la hoja de acciones sigue abierta debajo.
                Button {
                    showHelp = true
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
        .navigationDestination(isPresented: $showHelp) {
            HelpView(task: task)
        }
        .padding(.top)
    }

    private func finish(isSuccess: Bool) {
        let task = task
        // Una sola petición atómica; mientras dura, `TaskView` no deja volver a abrir las acciones.
        Task { await taskViewModel.completeTask(task, isSuccess: isSuccess) }
        isPresented = false
    }

    private func actionIcon(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .resizable()
            .scaledToFit()
            .foregroundColor(color)
    }
}
