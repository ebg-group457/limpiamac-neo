import SwiftUI
import AppKit

@main
struct LimpiaMacNeoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup("LimpiaMac Neo") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 980, minHeight: 640)
                .tint(Theme.accent)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) { }
            CommandGroup(replacing: .help) {
                Button("Guía de Acceso total al disco") {
                    appState.showFullDiskAccessGuide = true
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

// MARK: - Estado compartido

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case uninstaller
    case orphans
    case unused
    case duplicates

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uninstaller: return "Desinstalador desde raíz"
        case .orphans: return "Residuos huérfanos"
        case .unused: return "Apps sin usar"
        case .duplicates: return "Archivos duplicados"
        }
    }

    var subtitle: String {
        switch self {
        case .uninstaller: return "Borra una app con todos sus archivos"
        case .orphans: return "Restos de apps que ya borraste"
        case .unused: return "Apps que llevan tiempo sin abrirse"
        case .duplicates: return "Copias exactas en tus carpetas"
        }
    }

    var symbol: String {
        switch self {
        case .uninstaller: return "trash.slash"
        case .orphans: return "shippingbox"
        case .unused: return "clock.arrow.circlepath"
        case .duplicates: return "doc.on.doc"
        }
    }
}

final class AppState: ObservableObject {
    @Published var section: SidebarSection = .uninstaller
    /// App que se debe abrir en el desinstalador (viene de "Apps sin usar").
    @Published var pendingUninstallApp: URL?
    @Published var showFullDiskAccessGuide = false
    @Published var fullDiskAccess: FullDiskAccessChecker.Status = .unknown
    @Published var bannerDismissed = false

    init() {
        refreshFullDiskAccess()
    }

    func refreshFullDiskAccess() {
        DispatchQueue.global(qos: .userInitiated).async {
            let status = FullDiskAccessChecker.check()
            DispatchQueue.main.async {
                self.fullDiskAccess = status
            }
        }
    }

    func openUninstaller(for appURL: URL) {
        pendingUninstallApp = appURL
        section = .uninstaller
    }
}

// MARK: - Tema

enum Theme {
    /// Terracota cálida.
    static let accent = Color(red: 0.72, green: 0.36, blue: 0.24)
    /// Kraft.
    static let kraft = Color(red: 0.76, green: 0.62, blue: 0.42)
    /// Verde oliva para estados correctos.
    static let olive = Color(red: 0.36, green: 0.50, blue: 0.32)
    static let warning = Color(red: 0.80, green: 0.52, blue: 0.16)

    static let sidebarBackground = Color(red: 0.96, green: 0.93, blue: 0.88)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
}
