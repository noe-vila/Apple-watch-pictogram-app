//
//  TaskRoundedView.swift
//  WatchTFM Watch App
//
//  Created by Noe Vila Muñoz on 27/5/23.
//

import SwiftUI


struct TaskRoundedView: View {
    let task: PictoTask
    
    @State private var backDegree = 0.0
    @State private var frontDegree = -90.0
    @State private var isFlipped = false
    @State private var isAnimating = false
    
    let durationAndDelay : CGFloat = 0.3
    
    //MARK: Flip Card Function
    func flipCard () {
        // Un toque durante la animación (0,6 s) desincronizaría las dos caras.
        guard !isAnimating else { return }
        isAnimating = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2 * durationAndDelay) {
            isAnimating = false
        }
        isFlipped = !isFlipped
        if isFlipped {
            withAnimation(.linear(duration: durationAndDelay)) {
                backDegree = 90
            }
            withAnimation(.linear(duration: durationAndDelay).delay(durationAndDelay)){
                frontDegree = 0
            }
        } else {
            withAnimation(.linear(duration: durationAndDelay)) {
                frontDegree = -90
            }
            withAnimation(.linear(duration: durationAndDelay).delay(durationAndDelay)){
                backDegree = 0
            }
        }
    }
    //MARK: View Body
    var body: some View {
        // El progreso se deriva en cada tick: avanza con el tiempo y refleja "hecha" al instante.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let progress = task.taskTodayDone ? 1 : calculateTimePercentage(initial: task.startDate, end: task.endDate)
            ZStack {
                FrontCoinView(task: task, degree: backDegree, progress: progress)
                    .accessibilityHidden(isFlipped)
                BackCoinView(task: task, degree: frontDegree, progress: progress)
                    .accessibilityHidden(!isFlipped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .onTapGesture {
                flipCard ()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(task.name), de \(formattedTime(task.startDate)) a \(formattedTime(task.endDate))")
            .accessibilityValue(task.taskTodayDone ? "Hecha" : "\(Int(progress * 100)) por ciento")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Toca para girar")
            .accessibilityAction {
                flipCard()
            }
        }
    }
    
    private func formattedTime(_ date: Date) -> String {
        return DateFormatter.hourMinute.string(from: date)
    }
}

struct FrontCoinView: View {
    let task: PictoTask
    let degree: Double
    let progress: Double
    
    var body: some View {
        ZStack {
            Image(uiImage: task.uiImage)
                .resizable()
                .scaledToFill()
                .padding(.all)
                .clipShape(Circle())
                .accessibilityLabel(task.name)
            ProgressRing(color: Color(task.uiAvgColor), progress: progress)
        }
        .scaledToFill()
        .padding()
        .rotation3DEffect(Angle(degrees: degree), axis: (x: 0, y: 1, z: 0))
    }
}

struct BackCoinView: View {
    let task: PictoTask
    let degree: Double
    let progress: Double
    
    var body: some View {
        ZStack {
            VStack {
                Text(task.name.uppercased())
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 100)
                Image(systemName: "clock")
                    .frame(width: 20, height: 20)
                Text("\(formattedTime(task.startDate))")
                Text("\(formattedTime(task.endDate))")
            }
            .padding()
            .scaledToFit()
            ProgressRing(color: Color(task.uiAvgColor), progress: progress)
        }
        .scaledToFill()
        .padding()
        .rotation3DEffect(Angle(degrees: degree), axis: (x: 0, y: 1, z: 0))
    }
    
    private func formattedTime(_ date: Date) -> String {
        return DateFormatter.hourMinute.string(from: date)
    }
}

private struct ProgressRing: View {
    let color: Color
    let progress: Double

    @ViewBuilder
    var body: some View {
        Circle()
            .stroke(Color.black, lineWidth: 15)
        Circle()
            .stroke(color.opacity(0.5), lineWidth: 15)
        Circle()
            .trim(from: 0, to: progress)
            .stroke(
                color,
                style: StrokeStyle(
                    lineWidth: 15,
                    lineCap: .round
                )
            )
            .rotationEffect(.degrees(-90))
            .animation(.easeOut, value: progress)
    }
}
