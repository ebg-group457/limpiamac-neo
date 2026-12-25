import SwiftUI
import AppKit

struct ScanFolder: Identifiable, Hashable {
    let url: URL
    let title: String
    let symbol: String
    var isEnabled: Bool

    var id: String { url.standardizedFileURL.path }
}

final class DuplicatesViewModel: ObservableObject {
    @Published var folders: [ScanFolder] = []
    @Published var groups: [DuplicateGroup] = []
    @Published var isScanning = false
    @Published var phase = 0
    @Published var progressText = ""
    @Published var processed = 0
    @Published var total = 0
    @Published var hasScanned = false
    @Published var wasCancelled = false
    @Published var selectionNotice = ""
    /// Muestra la vista previa antes de enviar a la Papelera.
    @Published var showPreview = false

    private var token: CancelToken?

    init() {
        let home = SafetyRules.home
        folders = [
            ScanFolder(url: home.appendingPathComponent("Downloads", isDirectory: true), title: "Descargas", symbol: "arrow.down.circle", isEnabled: true),
            ScanFolder(url: home.appendingPathComponent("Documents", isDirectory: true), title: "Documentos", symbol: "doc.text", isEnabled: false),
            ScanFolder(url: home.appendingPathComponent("Desktop", isDirectory: true), title: "Escritorio", symbol: "menubar.dock.rectangle", isEnabled: false)
        ]
    }

    var selectedFolders: [URL] { folders.filter { $0.isEnabled }.map { $0.url } }

    var selectedFiles: [DuplicateFile] { groups.flatMap { $0.files.filter { $0.isSelected } } }
    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }
    var wastedBytes: Int64 { groups.reduce(0) { $0 + $1.wastedSpace } }

    func addFolders(_ urls: [URL]) {
        for url in urls {
            let path = url.standardizedFileURL.path
            if let i = folders.firstIndex(where: { $0.id == path }) {
                folders[i].isEnabled = true
            } else {
                folders.append(ScanFolder(url: url, title: url.lastPathComponent, symbol: "folder", isEnabled: true))
            }
        }
    }

    func setFolder(_ id: String, enabled: Bool) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].isEnabled = enabled
    }

    func removeFolder(_ id: String) {
        folders.removeAll { $0.id == id && !isQuickAccess($0) }
    }

    func isQuickAccess(_ folder: ScanFolder) -> Bool {
        let home = SafetyRules.home
        let quick = ["Downloads", "Documents", "Desktop"].map { home.appendingPathComponent($0).standardizedFileURL.path }
        return quick.contains(folder.id)
    }

    func scan() {
        let targets = selectedFolders
        guard !targets.isEmpty else { return }
        token?.cancel()
        let t = CancelToken()
        token = t
        isScanning = true
        wasCancelled = false
        hasScanned = false
        groups = []
        phase = 1
        processed = 0
        total = 0
        progressText = "Fase 1: agrupando por tamaño…"
        selectionNotice = ""

        DispatchQueue.global(qos: .userInitiated).async {
            let update: (DuplicateScanner.Progress) -> Void = { p in
                DispatchQueue.main.async {
                    guard !t.isCancelled else { return }
                    self.phase = p.phase
                    self.processed = p.processed
                    self.total = p.total
                    self.progressText = (p.phase == 1 ? "Fase 1: " : "Fase 2: ") + p.message
                }
            }
            let bySize = DuplicateScanner.groupBySize(folders: targets, progress: update, cancel: t)
            var result: [DuplicateGroup] = []
            if !t.isCancelled {
                DispatchQueue.main.async {
                    if !t.isCancelled {
                        self.phase = 2
                        self.progressText = "Fase 2: calculando SHA-256…"
                    }
                }
                result = DuplicateScanner.hashGroups(sizeGroups: bySize, progress: update, cancel: t)
            }
            let finalResult = result
            DispatchQueue.main.async {
                guard self.token === t else { return }
                self.isScanning = false
                self.hasScanned = true
                if t.isCancelled {
                    self.wasCancelled = true
                    self.groups = []
                } else {
                    self.groups = finalResult
                }
                self.progressText = ""
            }
        }
    }

    func cancel() {
        token?.cancel()
    }

    func setSelected(groupID: String, fileID: String, _ value: Bool) {
        guard let g = groups.firstIndex(where: { $0.id == groupID }),
              let f = groups[g].files.firstIndex(where: { $0.id == fileID }) else { return }
        if value && !DuplicateScanner.canSelect(fileID: fileID, in: groups[g]) {
            selectionNotice = "Siempre se conserva al menos una copia de cada grupo."
            return
        }
        selectionNotice = ""
        groups[g].files[f].isSelected = value
    }

    func keepOldest() {
        groups = groups.map { DuplicateScanner.apply(.oldest, to: $0) }
        selectionNotice = ""
    }

    func keepNewest() {
        groups = groups.map { DuplicateScanner.apply(.newest, to: $0) }
        selectionNotice = ""
    }

    func clearSelection() {
        groups = groups.map { DuplicateScanner.clearSelection($0) }
        selectionNotice = ""
    }

    func trashEntries() -> [TrashEntry] {
        let safe = DuplicateScanner.enforceKeepOne(groups)
        return safe.flatMap { g in
            g.files.filter { $0.isSelected }.map { f in
                TrashEntry(url: f.url, size: f.size, detail: "Duplicado · SHA-256 " + String(g.hash.prefix(12)) + "… · Modificado: " + Fmt.date(f.modified))
            }
        }
    }

    func applyReport(_ report: TrashReport) {
        let trashed = Set(report.trashed.map { $0.standardizedFileURL.path })
        guard !trashed.isEmpty else { return }
        for g in groups.indices {
            groups[g].files.removeAll { trashed.contains($0.url.standardizedFileURL.path) }
        }
        groups.removeAll { $0.files.count < 2 }
    }
}

struct DuplicatesView: View {
    @StateObject private var model = DuplicatesViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ModuleHeader(
                    title: "Archivos duplicados",
                    subtitle: "Encuentra copias exactas (mismo tamaño y mismo SHA-256) en las carpetas que elijas.",
                    symbol: "doc.on.doc"
                )
                if model.isScanning {
                    Button("Cancelar") { model.cancel() }
                } else {
                    Button {
                        model.scan()
                    } label: {
                        Label(model.hasScanned ? "Volver a escanear" : "Escanear", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selectedFolders.isEmpty)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            folderBar
                .padding(.horizontal, 18)

            Divider()

            content

            if model.hasScanned && !model.groups.isEmpty && !model.isScanning {
                Divider()
                footer
            }
        }
        .sheet(isPresented: $model.showPreview) {
            TrashPreviewSheet(
                title: "Vista previa: duplicados",
                entries: model.trashEntries(),
                note: "En cada grupo se conserva al menos una copia."
            ) { report in
                model.applyReport(report)
            }
        }
    }

    private var folderBar: some View {
        HStack(spacing: 8) {
            Text("Carpetas:")
                .foregroundStyle(.secondary)
            ForEach(model.folders) { folder in
                HStack(spacing: 4) {
                    Toggle(isOn: Binding(
                        get: { folder.isEnabled },
                        set: { model.setFolder(folder.id, enabled: $0) }
                    )) {
                        Label(folder.title, systemImage: folder.symbol)
                    }
                    .toggleStyle(.checkbox)
                    .disabled(model.isScanning)
                    .help(folder.url.path)
                    if !model.isQuickAccess(folder) {
                        Button {
                            model.removeFolder(folder.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.isScanning)
                        .help("Quitar esta carpeta")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(folder.isEnabled ? Theme.kraft.opacity(0.18) : Color.secondary.opacity(0.08), in: Capsule())
            }
            Button {
                model.addFolders(Panels.chooseFolders())
            } label: {
                Label("Agregar carpeta…", systemImage: "folder.badge.plus")
            }
            .disabled(model.isScanning)
            Spacer()
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            VStack(spacing: 12) {
                if model.total > 0 {
                    ProgressView(value: Double(model.processed), total: Double(model.total))
                        .frame(width: 320)
                } else {
                    ProgressView()
                        .frame(width: 320)
                }
                Text(model.progressText)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 520)
                Text(model.phase == 1 ? "Paso 1 de 2: agrupar por tamaño" : "Paso 2 de 2: comparar contenido con SHA-256")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasScanned {
            EmptyStateView(
                symbol: "doc.on.doc",
                title: "Elige carpetas y escanea",
                message: "Marca Descargas, Documentos o Escritorio, o agrega otra carpeta. Se ignoran archivos vacíos, enlaces, paquetes como .app y .DS_Store."
            )
        } else if model.wasCancelled {
            EmptyStateView(
                symbol: "stop.circle",
                title: "Escaneo cancelado",
                message: "Pulsa «Escanear» para empezar de nuevo."
            )
        } else if model.groups.isEmpty {
            EmptyStateView(
                symbol: "checkmark.seal",
                title: "No se encontraron duplicados",
                message: "No hay copias exactas en las carpetas elegidas."
            )
        } else {
            List {
                ForEach(model.groups) { group in
                    Section {
                        ForEach(group.files) { file in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { file.isSelected },
                                    set: { model.setSelected(groupID: group.id, fileID: file.id, $0) }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(file.name)
                                        .lineLimit(1)
                                    Text(file.folder)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text("Modificado: " + Fmt.date(file.modified))
                                    Text("Creado: " + Fmt.date(file.created))
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                Button {
                                    AppScanner.revealInFinder([file.url])
                                } label: {
                                    Image(systemName: "folder")
                                }
                                .buttonStyle(.borderless)
                                .help("Mostrar en Finder")
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.on.square")
                                .foregroundStyle(Theme.accent)
                            Text("\(group.files.count) copias de \(Fmt.bytes(group.size))")
                                .font(.headline)
                            Text("SHA-256 " + String(group.hash.prefix(10)) + "…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Se pueden liberar " + Fmt.bytes(group.wastedSpace))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                model.keepOldest()
            } label: {
                Label("Dejar el más antiguo", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Button {
                model.keepNewest()
            } label: {
                Label("Dejar el más reciente", systemImage: "clock")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            Button("Limpiar selección") { model.clearSelection() }
                .controlSize(.large)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(model.groups.count) grupos · hasta \(Fmt.bytes(model.wastedBytes)) repetidos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !model.selectionNotice.isEmpty {
                    Text(model.selectionNotice)
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(model.selectedFiles.count) marcados")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(model.selectedBytes))
                    .font(.headline)
                    .monospacedDigit()
            }
            Button {
                model.showPreview = true
            } label: {
                Label("Enviar duplicados a la Papelera", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.selectedFiles.isEmpty)
        }
        .padding(12)
    }
}
