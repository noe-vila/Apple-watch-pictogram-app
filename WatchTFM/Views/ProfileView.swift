//
//  ProfileView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 25/5/23.
//

import SwiftUI

struct ProfileView: View {
    @State private var showSettings = false
    /// Tarea cuyas estadísticas se muestran; un único `.sheet(item:)` para toda la rejilla.
    @State private var selectedTask: PictoTask?
    @ObservedObject var viewModel: LoginViewModel
    @ObservedObject var taskViewModel: TaskViewModel
    @Environment(\.colorScheme) var colorScheme
    
    @State private var isShowingStatisticsIcon = false
    
    var body: some View {
        if viewModel.isProfileLoggedIn  {
            VStack(spacing: 8) {
                HStack {
                    if isShowingStatisticsIcon {Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
                            .resizable()
                            .frame(width: 30, height: 30)
                            .aspectRatio(contentMode: .fit)
                            .foregroundColor(Color.primary)
                    }
                    
                    Text("Estadísticas".uppercased())
                        .font(.headline)
                        .frame(height: 30)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        withAnimation {
                            isShowingStatisticsIcon = true
                        }
                    }
                }
                
                ScrollView {
                    LazyVGrid(columns: gridItems, spacing: 20) {
                        ForEach(taskViewModel.getAlphabeticalTaskItems()) { task in
                            Button(action: {
                                selectedTask = task
                            }) {
                                VStack {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 20)
                                            .strokeBorder(Color.gray, lineWidth: 4)
                                            .frame(width: 75, height: 75)
                                            .background(RoundedRectangle(cornerRadius: 20).foregroundColor(Color.white.opacity(0.8)))
                                        Image(uiImage: task.uiImage)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 50, height: 50)
                                    }
                                    Text(task.name)
                                        .foregroundColor(colorScheme == .dark ? Color.white : Color.black)
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .accessibilityLabel("Estadísticas de \(task.name)")
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .sheet(item: $selectedTask) { task in
                    // Siempre la versión actual de la tarea: las estadísticas cambian al recargar o al consultar la ayuda.
                    StatisticsView(task: taskViewModel.getTaskItems().first { $0.id == task.id } ?? task)
                }
                
            }
            .navigationBarItems(trailing:
                                    Button(action: {
                showSettings.toggle()
            }) {
                Image(systemName: "gear")
                    .foregroundColor(Color.primary)
                    .rotationEffect(.degrees(showSettings ? 180 : 0))
                    .animation(.easeInOut, value: showSettings)
            }
            .accessibilityLabel("Ajustes")
            )
            .sheet(isPresented: $showSettings) {
                SettingsView(showSettings: $showSettings, viewModel: viewModel)
            }
        } else {
            VStack {
                Spacer()
                LoginView(viewModel: viewModel)
                Spacer()
            }
            Spacer()
        }
    }
}

/// Columnas adaptativas: caben las que quepan en el ancho disponible (ya descontado el padding).
private let gridItems = [GridItem(.adaptive(minimum: 80), spacing: 10)]
