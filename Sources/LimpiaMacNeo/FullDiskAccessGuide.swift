import SwiftUI
import AppKit

struct FullDiskAccessBanner: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 20))
                .foregroundStyle(Theme.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Dale a LimpiaMac Neo Acceso total al disco")
                    .font(.callout.weight(.semibold))
                Text("Sin ese permiso, macOS oculta algunas carpetas de Library y el escaneo puede quedar incompleto.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cómo activarlo") {
                appState.showFullDiskAccessGuide = true
            }
            Button("Volver a comprobar") {
                appState.refreshFullDiskAccess()
            }
            Button {
                appState.bannerDismissed = true
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Ocultar este aviso")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.warning.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct FullDiskAccessGuide: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private let steps: [(String, String)] = [
        ("1", "Pulsa «Abrir Ajustes del Sistema». Se abre Privacidad y seguridad, en la sección Acceso total al disco."),
        ("2", "Busca «LimpiaMac Neo» en la lista y activa su interruptor. Si te pide la contraseña o Touch ID, confírmalo."),
        ("3", "Si no aparece en la lista, pulsa el botón «+», ve a Aplicaciones, elige «LimpiaMac Neo» y pulsa Abrir."),
        ("4", "macOS puede pedir cerrar y volver a abrir la app. Hazlo y luego pulsa «Volver a comprobar» aquí.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Acceso total al disco")
                        .font(.system(.title2, design: .serif).weight(.semibold))
                    Text("Permite ver todos los archivos de las apps en Library.")
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: statusSymbol)
                    .foregroundStyle(statusColor)
                Text(appState.fullDiskAccess.label)
                    .font(.callout.weight(.medium))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(statusColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 12) {
                ForEach(steps, id: \.0) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Text(step.0)
                            .font(.callout.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Theme.accent, in: Circle())
                        Text(step.1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Text("LimpiaMac Neo nunca borra nada de forma definitiva: todo lo que quites se mueve a la Papelera y lo puedes recuperar.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    openSettings()
                } label: {
                    Label("Abrir Ajustes del Sistema", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)

                Button("Volver a comprobar") {
                    appState.refreshFullDiskAccess()
                }

                Spacer()

                Button("Cerrar") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private var statusSymbol: String {
        switch appState.fullDiskAccess {
        case .granted: return "checkmark.shield"
        case .denied: return "exclamationmark.shield"
        case .unknown: return "questionmark.circle"
        }
    }

    private var statusColor: Color {
        switch appState.fullDiskAccess {
        case .granted: return Theme.olive
        case .denied: return Theme.warning
        case .unknown: return .secondary
        }
    }

    private func openSettings() {
        if !NSWorkspace.shared.open(FullDiskAccessChecker.settingsURL) {
            NSWorkspace.shared.open(FullDiskAccessChecker.settingsURLModern)
        }
    }
}
