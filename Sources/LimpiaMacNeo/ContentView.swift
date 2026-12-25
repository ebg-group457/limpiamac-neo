import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var updates = UpdateController()

    var body: some View {
        NavigationSplitView {
            SidebarView(updates: updates)
                .navigationSplitViewColumnWidth(min: 240, ideal: 270, max: 320)
        } detail: {
            VStack(spacing: 0) {
                if appState.fullDiskAccess != .granted && !appState.bannerDismissed {
                    FullDiskAccessBanner()
                }
                detailView
            }
        }
        .sheet(isPresented: $appState.showFullDiskAccessGuide) {
            FullDiskAccessGuide()
                .environmentObject(appState)
        }
        .sheet(isPresented: $updates.showSheet) {
            UpdateSheet(updates: updates)
        }
        .onAppear {
            updates.autoCheck()
        }
    }

    @ViewBuilder
    private var detailView: some View {
        switch appState.section {
        case .uninstaller:
            UninstallerView()
        case .orphans:
            OrphansView()
        case .unused:
            UnusedAppsView()
        case .duplicates:
            DuplicatesView()
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var updates: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent)
                        .frame(width: 36, height: 36)
                    Image(systemName: "sparkles")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color(red: 0.99, green: 0.96, blue: 0.90))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("LimpiaMac Neo")
                        .font(.system(.title3, design: .serif).weight(.semibold))
                    Text("Tu Mac, ordenado y seguro")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)

            List(selection: Binding<SidebarSection?>(
                get: { appState.section },
                set: { if let s = $0 { appState.section = s } }
            )) {
                Section("Herramientas") {
                    ForEach(SidebarSection.allCases) { section in
                        HStack(spacing: 10) {
                            Image(systemName: section.symbol)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(section.title)
                                    .font(.body.weight(.medium))
                                Text(section.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: appState.fullDiskAccess == .granted ? "checkmark.shield" : "lock.shield")
                        .foregroundStyle(appState.fullDiskAccess == .granted ? Theme.olive : Theme.warning)
                    Text(appState.fullDiskAccess == .granted ? "Acceso total al disco activo" : "Acceso total al disco pendiente")
                        .font(.caption)
                }
                Button {
                    appState.showFullDiskAccessGuide = true
                } label: {
                    Label("Ver guía de permisos", systemImage: "questionmark.circle")
                        .font(.caption)
                }
                .buttonStyle(.link)
                Divider()
                UpdateFooterView(updates: updates)
                Divider()
                Label("Todo va a la Papelera, nada se borra para siempre", systemImage: "trash")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
        .background(Theme.sidebarBackground.opacity(0.55))
    }
}

// MARK: - Componentes comunes

struct ModuleHeader: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Theme.accent)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.title2, design: .serif).weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct AppIconView: View {
    let url: URL
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: AppScanner.icon(for: url))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.kraft)
            Text(title)
                .font(.system(.title3, design: .serif))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}

struct SizeText: View {
    let bytes: Int64?

    var body: some View {
        if let bytes {
            Text(Fmt.bytes(bytes))
                .monospacedDigit()
        } else {
            Text("Calculando…")
                .foregroundStyle(.secondary)
        }
    }
}

struct CategoryBadge: View {
    let text: String
    var color: Color = Theme.kraft

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }
}

/// Selector de archivos y carpetas con NSOpenPanel.
enum Panels {
    static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Elegir una app"
        panel.message = "Escoge la app (.app) que quieres revisar."
        panel.prompt = "Elegir"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolders() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Agregar carpetas"
        panel.message = "Escoge una o varias carpetas donde buscar duplicados."
        panel.prompt = "Agregar"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }
}
