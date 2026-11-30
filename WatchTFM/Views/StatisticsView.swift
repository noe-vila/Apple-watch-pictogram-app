//
//  StatisticsView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 25/5/23.
//

import SwiftUI
import Charts

/// Estadísticas de una tarea: veces conseguida / no conseguida, consultas de la ayuda en el
/// reloj y tiempo usado de media (progreso en el momento de terminarla).
struct StatisticsView: View {
    let task: PictoTask
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var stats: TaskStats { task.stats }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header

                    Text("Hecha hoy: \(task.taskTodayDone ? "Sí" : "No")")
                        .font(.headline)

                    if stats.finishedCount == 0 && stats.helpCount == 0 {
                        emptyState
                    } else {
                        countsChart
                        summary
                    }
                }
                .padding()
            }
            .navigationTitle("Estadísticas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
    }

    // MARK: - Cabecera

    private var header: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.gray, lineWidth: 4)
                    .frame(width: 80, height: 80)
                    .background(RoundedRectangle(cornerRadius: 20).foregroundColor(colorScheme == .light ? Color.clear : Color.primary))
                Image(uiImage: task.uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 60, height: 60)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(task.name)
                    .font(.title2)
                Label(timeRange, systemImage: "clock")
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(task.name), de \(formattedTime(task.startDate)) a \(formattedTime(task.endDate))")
    }

    private var timeRange: String {
        "\(formattedTime(task.startDate)) – \(formattedTime(task.endDate))"
    }

    // MARK: - Sin datos

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 44))
                .foregroundColor(.secondary)
                .accessibilityHidden(true)
            Text("Aún no hay datos de esta tarea")
                .font(.headline)
            Text("Aparecerán cuando la tarea se termine o se consulte la ayuda en el reloj.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Gráfico

    private struct Bar: Identifiable {
        let label: String
        let count: Int
        let color: Color
        var id: String { label }
    }

    private var bars: [Bar] {
        [
            Bar(label: "Conseguida", count: stats.successCount, color: .green),
            Bar(label: "No conseguida", count: stats.failedCount, color: .red),
            Bar(label: "Ayuda", count: stats.helpCount, color: .purple)
        ]
    }

    private var countsChart: some View {
        let maxCount = max(bars.map(\.count).max() ?? 0, 1)
        // Solo marcas enteras en el eje Y (son recuentos).
        let step = max(1, Int((Double(maxCount) / 4).rounded(.up)))
        return Chart(bars) { bar in
            BarMark(
                x: .value("Resultado", bar.label),
                y: .value("Veces", bar.count)
            )
            .foregroundStyle(bar.color)
            .annotation(position: .top) {
                Text("\(bar.count)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .chartYScale(domain: 0...(maxCount + step))
        .chartYAxis {
            AxisMarks(values: .stride(by: Double(step)))
        }
        .frame(height: 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartSummary)
    }

    private var chartSummary: String {
        "Conseguida \(times(stats.successCount)), no conseguida \(times(stats.failedCount)), ayuda consultada \(times(stats.helpCount))."
    }

    private func times(_ count: Int) -> String {
        count == 1 ? "1 vez" : "\(count) veces"
    }

    // MARK: - Resumen

    private var summary: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let average = stats.averageProgress {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tiempo usado de media: \(percent(average)) %")
                    Gauge(value: average) {
                        EmptyView()
                    }
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            if stats.finishedCount > 0 {
                Text("Porcentaje de éxito: \(percent(Double(stats.successCount) / Double(stats.finishedCount))) %")
            }
        }
    }

    private func percent(_ fraction: Double) -> Int {
        Int((fraction * 100).rounded())
    }

    private func formattedTime(_ date: Date) -> String {
        DateFormatter.hourMinute.string(from: date)
    }
}
