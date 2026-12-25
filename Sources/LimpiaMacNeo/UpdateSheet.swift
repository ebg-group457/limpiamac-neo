import SwiftUI
import AppKit

struct UpdateSheet: View {
    @ObservedObject var updates: UpdateController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Actualización de LimpiaMac Neo")
                        .font(.system(.title2, design: .serif).weight(.semibold))
                    Text("Se descarga desde GitHub y la app se reinicia sola.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 24) {
                versionBox(title: "Instalada", value: updates.installedLabel, color: .secondary)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                versionBox(title: "Nueva", value: updates.availableRelease.map { "v" + $0.version } ?? "—", color: Theme.accent)
                Spacer()
            }
            .padding(12)
            .background(Theme.kraft.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))

            Text("Novedades")
                .font(.headline)
            ScrollView {
                Text(notes)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(minHeight: 160)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

            if updates.phase == .downloading {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: updates.progress)
                    Text("Descargando… \(Int(updates.progress * 100)) %")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if updates.phase == .installing || updates.phase == .readyToRestart {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(updates.sheetMessage)
                        .font(.callout)
                }
            }

            if !updates.sheetMessage.isEmpty && updates.phase != .installing && updates.phase != .readyToRestart && updates.phase != .downloading {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: updates.phase == .failed ? "exclamationmark.triangle" : "info.circle")
                        .foregroundStyle(updates.phase == .failed ? Theme.warning : Theme.olive)
                    Text(updates.sheetMessage)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Button {
                    updates.openReleasePage()
                } label: {
                    Label("Ver en GitHub", systemImage: "safari")
                }
                .buttonStyle(.link)

                Spacer()

                Button("Más tarde") {
                    updates.showSheet = false
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(updates.phase == .downloading || updates.phase == .installing || updates.phase == .readyToRestart)

                Button {
                    updates.installUpdate()
                } label: {
                    Label("Actualizar ahora", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(updates.isBusy || updates.availableAsset == nil)
            }
        }
        .padding(22)
        .frame(width: 600, height: 500)
    }

    private var notes: String {
        let body = updates.availableRelease?.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return body.isEmpty ? "Esta versión no incluye notas." : body
    }

    private func versionBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
        }
    }
}
