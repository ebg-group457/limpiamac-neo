import SwiftUI
import AppKit

/// Estado de la vista previa. Usa ObservableObject en lugar del estado local de la vista para compilar
/// con las Command Line Tools sin Xcode (donde no está el macro SwiftUIMacros.StateMacro).
final class TrashPreviewState: ObservableObject {
    @Published var isWorking = false
    @Published var report: TrashReport?
    /// true mientras se espera la contraseña de administrador.
    @Published var isElevating = false
    /// Aviso del reintento con administrador (por ejemplo, si se canceló la contraseña).
    @Published var adminNotice = ""
    /// true si el usuario canceló la contraseña o si el reintento dejó errores.
    @Published var elevationHadProblem = false
}

/// Vista previa obligatoria antes de mover cualquier cosa a la Papelera.
struct TrashPreviewSheet: View {
    let title: String
    let entries: [TrashEntry]
    /// Texto adicional, por ejemplo una aclaración del módulo.
    var note: String? = nil
    /// Se llama al terminar, con el resultado, para que la vista actualice sus listas.
    let onFinished: (TrashReport) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var state = TrashPreviewState()

    private var totalBytes: Int64 { entries.reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let report = state.report {
                resultView(report)
            } else {
                previewView
            }
        }
        .padding(22)
        .frame(width: 760, height: 580)
    }

    private var previewView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "trash")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.title2, design: .serif).weight(.semibold))
                    Text("Revisa la lista antes de continuar.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .foregroundStyle(Theme.olive)
                Text("Todo esto se moverá a la Papelera de macOS. No se borra nada de forma definitiva: puedes recuperarlo desde la Papelera mientras no la vacíes.")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(Theme.olive.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))

            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            List(entries) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                        .resizable()
                        .frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.url.lastPathComponent)
                            .font(.body.weight(.medium))
                        Text(entry.url.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        if !entry.detail.isEmpty {
                            Text(entry.detail)
                                .font(.caption2)
                                .foregroundStyle(Theme.kraft)
                        }
                    }
                    Spacer()
                    Text(Fmt.bytes(entry.size))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)

            HStack {
                Text("\(entries.count) \(entries.count == 1 ? "elemento" : "elementos")")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Espacio a liberar al vaciar la Papelera: ")
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(totalBytes))
                    .font(.headline)
                    .monospacedDigit()
            }

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(state.isWorking)
                Button {
                    performTrash()
                } label: {
                    if state.isWorking {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Mover a la Papelera", systemImage: "trash")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(state.isWorking || entries.isEmpty)
            }
        }
    }

    @ViewBuilder
    private func resultView(_ report: TrashReport) -> some View {
        let pending = report.permissionFailures
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: report.failures.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.system(size: 28))
                    .foregroundStyle(report.failures.isEmpty ? Theme.olive : Theme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.failures.isEmpty ? "Listo, quedó en la Papelera" : "Algunos elementos no se pudieron mover")
                        .font(.system(.title2, design: .serif).weight(.semibold))
                    Text("\(report.trashed.count) de \(entries.count) \(entries.count == 1 ? "elemento fue" : "elementos fueron") a la Papelera (\(Fmt.bytes(report.trashedBytes))).")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !pending.isEmpty {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(pending.count) \(pending.count == 1 ? "elemento necesita" : "elementos necesitan") permisos de administrador")
                            .font(.callout.weight(.semibold))
                        Text("Puedes moverlos a la Papelera desde aquí. macOS te pedirá la contraseña de administrador una sola vez. No se borra nada: quedan en tu Papelera.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        elevate(report)
                    } label: {
                        if state.isElevating {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Mover con contraseña de administrador", systemImage: "key.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(state.isElevating)
                }
                .padding(12)
                .background(Theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            if !state.adminNotice.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Theme.warning)
                    Text(state.adminNotice)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !report.failures.isEmpty {
                List(report.failures) { failure in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: failure.permissionDenied ? "lock" : "xmark.circle")
                            .foregroundStyle(Theme.warning)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(failure.url.path)
                                .font(.caption)
                                .textSelection(.enabled)
                                .lineLimit(2)
                                .truncationMode(.middle)
                            Text(failure.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Mostrar en Finder") {
                            AppScanner.revealInFinder([failure.url])
                        }
                        .controlSize(.small)
                    }
                }
                .listStyle(.inset)

                // Finder queda solo como alternativa secundaria.
                if !pending.isEmpty && state.elevationHadProblem {
                    Button {
                        AppScanner.revealInFinder(pending.map { $0.url })
                    } label: {
                        Label("Mostrar en Finder los que requieren permisos", systemImage: "folder")
                    }
                    .buttonStyle(.link)
                }
            } else {
                Spacer()
                HStack {
                    Spacer()
                    Button("Abrir la Papelera") {
                        let trash = SafetyRules.home.appendingPathComponent(".Trash")
                        NSWorkspace.shared.open(trash)
                    }
                    Spacer()
                }
                Spacer()
            }

            HStack {
                Spacer()
                Button("Cerrar") {
                    onFinished(report)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(state.isElevating)
            }
        }
    }

    /// Reintenta con permisos de administrador los elementos que fallaron por permisos.
    private func elevate(_ current: TrashReport) {
        let pending = current.permissionFailures
        guard !pending.isEmpty else { return }
        state.isElevating = true
        state.adminNotice = ""
        let urls = pending.map { $0.url }
        var sizes: [String: Int64] = [:]
        for entry in entries { sizes[entry.url.standardizedFileURL.path] = entry.size }
        let first = current
        DispatchQueue.global(qos: .userInitiated).async {
            let retry = TrashService.moveToTrashWithAdminPrivileges(urls, sizes: sizes)
            let merged = TrashService.merge(first: first, retry: retry, retried: urls)
            DispatchQueue.main.async {
                self.state.report = merged
                self.state.isElevating = false
                let cancelled = retry.failures.contains { $0.reason == TrashService.adminCancelledMessage }
                if cancelled {
                    self.state.adminNotice = TrashService.adminCancelledMessage
                    self.state.elevationHadProblem = true
                } else if !retry.failures.isEmpty {
                    let moved = retry.trashed.count
                    let details = retry.failures.map { $0.url.lastPathComponent + ": " + $0.reason }.joined(separator: " ")
                    self.state.adminNotice = "Con permisos de administrador se movieron \(moved) de \(urls.count). " + details
                    self.state.elevationHadProblem = true
                } else {
                    self.state.adminNotice = "Con permisos de administrador se movieron \(retry.trashed.count) \(retry.trashed.count == 1 ? "elemento" : "elementos") a la Papelera."
                    self.state.elevationHadProblem = false
                }
                // Refresca la lista del módulo con todo lo que ya llegó a la Papelera.
                self.onFinished(merged)
            }
        }
    }

    private func performTrash() {
        state.isWorking = true
        let items = entries
        DispatchQueue.global(qos: .userInitiated).async {
            let result = TrashService.moveToTrash(items)
            DispatchQueue.main.async {
                self.state.report = result
                self.state.isWorking = false
            }
        }
    }
}
