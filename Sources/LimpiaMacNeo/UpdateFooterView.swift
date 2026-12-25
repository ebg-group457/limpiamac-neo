import SwiftUI

/// Pie de la barra lateral: versión instalada, búsqueda manual y aviso de versión nueva.
struct UpdateFooterView: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "app.badge")
                    .foregroundStyle(Theme.kraft)
                Text("Versión " + updates.installedLabel)
                    .font(.caption)
                Spacer()
            }
            Button {
                updates.manualCheck()
            } label: {
                if updates.phase == .checking {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("Buscando…").font(.caption)
                    }
                } else {
                    Label("Buscar actualizaciones", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                }
            }
            .buttonStyle(.link)
            .disabled(updates.phase == .checking)

            if let label = updates.availableLabel {
                Button {
                    updates.openSheet()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkle")
                        Text(label)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.accent.opacity(0.16), in: Capsule())
                    .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .help("Ver la actualización disponible")
            }

            if !updates.statusMessage.isEmpty {
                Text(updates.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
