//
//  HelpView.swift
//  WatchTFM Watch App
//

import SwiftUI
import WatchKit

/// Pantalla de calma de la tarea en curso. Cada presentación registra una consulta de la ayuda.
struct HelpView: View {
    let task: PictoTask
    @EnvironmentObject var taskViewModel: TaskViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isBreathingIn = false
    @State private var didRecordHelp = false

    private let pictogramSize: CGFloat = 80

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(Color(task.uiAvgColor).opacity(0.35))
                            .frame(width: pictogramSize + 30, height: pictogramSize + 30)
                            .scaleEffect(isBreathingIn ? 1.0 : 0.8)
                        Image(uiImage: task.uiImage)
                            .resizable()
                            .scaledToFit()
                            .padding(10)
                            .frame(width: pictogramSize, height: pictogramSize)
                            .background(Circle().fill(Color.white))
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color(task.uiAvgColor), lineWidth: 5))
                    }
                    Text(task.name.uppercased())
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                    Text("Respira despacio")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Ayuda para \(task.name). Respira despacio.")

                Button("Volver") {
                    dismiss()
                }
                .accessibilityLabel("Volver")
            }
        }
        .onAppear {
            startBreathing()
            // `onAppear` puede repetirse en la misma presentación: una sola consulta registrada.
            guard !didRecordHelp else { return }
            didRecordHelp = true
            WKInterfaceDevice.current().play(.click)
            let task = task
            Task { await taskViewModel.requestHelp(task: task) }
        }
    }

    /// Círculo que crece y decrece despacio: 4 s para inspirar y 4 s para espirar.
    /// Con "Reducir movimiento" se queda quieto.
    private func startBreathing() {
        guard !reduceMotion else {
            isBreathingIn = true
            return
        }
        withAnimation(.easeInOut(duration: 4).repeatForever(autoreverses: true)) {
            isBreathingIn = true
        }
    }
}
