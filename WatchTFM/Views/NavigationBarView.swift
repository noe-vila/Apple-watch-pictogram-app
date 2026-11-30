//
//  NavigationBarView.swift
//  WatchTFM
//
//  Created by Noe Vila Muñoz on 23/5/23.
//

import SwiftUI

enum AppTab: String {
    case home = "Home"
    case search = "Search"
    case add = "Add"
    case profile = "Profile"

    /// Etiqueta de VoiceOver del botón de la pestaña.
    var accessibilityLabel: String {
        switch self {
        case .home: return "Inicio"
        case .search: return "Buscar"
        case .add: return "Añadir"
        case .profile: return "Perfil"
        }
    }
}

struct NavigationBarView: View {
    @Binding var selectedTab: AppTab

    var body: some View {
        HStack(spacing: 0) {
            TabButton(imageName: "house", selectedImageName: "house.fill", tabName: .home, selectedTab: $selectedTab)
            Spacer()
            TabButton(imageName: "magnifyingglass.circle", selectedImageName: "magnifyingglass.circle.fill", tabName: .search, selectedTab: $selectedTab)
            Spacer()
            TabButton(imageName: "plus.circle", selectedImageName: "plus.circle.fill", tabName: .add, selectedTab: $selectedTab)
            Spacer()
            TabButton(imageName: "person", selectedImageName: "person.fill", tabName: .profile, selectedTab: $selectedTab)
        }
        .padding()
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TabButton: View {
    let imageName: String
    let selectedImageName: String
    let tabName: AppTab
    @Binding var selectedTab: AppTab
    
    var body: some View {
        Button(action: {
            selectedTab = tabName
        }) {
            Image(systemName: selectedTab == tabName ? selectedImageName : imageName)
                .font(.system(size: 25))
                .foregroundColor(selectedTab == tabName ? Color.primary : .gray)
                .padding(.vertical, 8)
                .padding(.horizontal, 16)
        }
        .accessibilityLabel(tabName.accessibilityLabel)
        .accessibilityAddTraits(selectedTab == tabName ? .isSelected : [])
    }
}

/// Apariencia global de la barra de navegación. Se aplica una vez al arrancar (`WatchTFMApp.init`);
/// usa colores del sistema para respetar el modo oscuro.
enum AppAppearance {
    static func configure() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundColor = .systemBackground
        appearance.shadowColor = .clear
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
    }
}
