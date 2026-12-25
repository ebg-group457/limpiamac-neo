import SwiftUI
import AppKit

final class OrphansViewModel: ObservableObject {
    @Published var groups: [OrphanGroup] = []
    @Published var isScanning = false
    @Published var progressText = ""
    @Published var hasScanned = false
    @Published var includeSystemLibrary = false
    @Published var includeNameMatches = true
    @Published var searchText = ""
    /// Muestra la vista previa antes de enviar a la Papelera.
    @Published var showPreview = false

    private var token: CancelToken?

    var visibleGroups: [OrphanGroup] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return groups }
        return groups.filter { g in
            g.title.localizedCaseInsensitiveContains(q)
                || g.items.contains { $0.url.path.localizedCaseInsensitiveContains(q) }
        }
    }

    var selectedItems: [OrphanItem] {
        groups.flatMap { $0.selectedItems }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    var totalBytes: Int64 { groups.reduce(0) { $0 + $1.totalSize } }

    func scan() {
        token?.cancel()
        let t = CancelToken()
        token = t
        isScanning = true
        progressText = "Preparando…"
        var options = OrphanScanner.Options()
        options.includeSystemLibrary = includeSystemLibrary
        options.includeNameMatches = includeNameMatches
        DispatchQueue.global(qos: .userInitiated).async {
            let result = OrphanScanner.scan(options: options, progress: { text in
                DispatchQueue.main.async {
                    if !t.isCancelled { self.progressText = text }
                }
            }, cancel: t)
            DispatchQueue.main.async {
                guard !t.isCancelled else { return }
                self.groups = result
                self.isScanning = false
                self.hasScanned = true
                self.progressText = ""
            }
        }
    }

    func cancel() {
        token?.cancel()
        isScanning = false
        progressText = ""
    }

    func setItem(_ itemID: String, in groupID: String, _ value: Bool) {
        guard let g = groups.firstIndex(where: { $0.id == groupID }),
              let i = groups[g].items.firstIndex(where: { $0.id == itemID }) else { return }
        groups[g].items[i].isSelected = value
    }

    func setGroup(_ groupID: String, _ value: Bool) {
        guard let g = groups.firstIndex(where: { $0.id == groupID }) else { return }
        for i in groups[g].items.indices { groups[g].items[i].isSelected = value }
    }

    func selectAll(_ value: Bool) {
        for g in groups.indices {
            for i in groups[g].items.indices { groups[g].items[i].isSelected = value }
        }
    }

    /// Marca todos los residuos seguros (los detectados por identificador) y desmarca los detectados solo por nombre.
    func selectSafe() {
        for g in groups.indices {
            let safe = !groups[g].byName
            for i in groups[g].items.indices { groups[g].items[i].isSelected = safe }
        }
    }

    func trashEntries() -> [TrashEntry] {
        groups.flatMap { g in
            g.selectedItems.map { item in
                TrashEntry(url: item.url, size: item.size, detail: g.title + " · " + item.category.rawValue + " · " + item.location)
            }
        }
    }

    func applyReport(_ report: TrashReport) {
        let trashed = Set(report.trashed.map { $0.standardizedFileURL.path })
        guard !trashed.isEmpty else { return }
        for g in groups.indices {
            groups[g].items.removeAll { trashed.contains($0.url.standardizedFileURL.path) }
        }
        groups.removeAll { $0.items.isEmpty }
    }
}

struct OrphansView: View {
    @StateObject private var model = OrphansViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ModuleHeader(
                    title: "Residuos huérfanos",
                    subtitle: "Restos en Library de apps que ya no están instaladas. Los archivos de Apple y del sistema siempre se excluyen.",
                    symbol: "shippingbox"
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
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            HStack(spacing: 16) {
                Toggle("Incluir /Library (de todo el Mac)", isOn: $model.includeSystemLibrary)
                    .disabled(model.isScanning)
                Toggle("Incluir coincidencias por nombre", isOn: $model.includeNameMatches)
                    .disabled(model.isScanning)
                    .help("Carpetas con nombre de app en Application Support, Caches y Logs. Vienen desmarcadas.")
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filtrar", text: $model.searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                }
            }
            .toggleStyle(.checkbox)
            .padding(.horizontal, 18)

            Divider()

            content

            if model.hasScanned && !model.groups.isEmpty {
                Divider()
                footer
            }
        }
        .sheet(isPresented: $model.showPreview) {
            TrashPreviewSheet(
                title: "Vista previa: residuos huérfanos",
                entries: model.trashEntries(),
                note: "Si reconoces alguno de estos elementos como parte de una app que todavía usas, cancela y desmárcalo."
            ) { report in
                model.applyReport(report)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isScanning {
            VStack(spacing: 10) {
                ProgressView()
                Text(model.progressText.isEmpty ? "Escaneando…" : model.progressText)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !model.hasScanned {
            EmptyStateView(
                symbol: "shippingbox",
                title: "Busca restos de apps borradas",
                message: "Pulsa «Escanear» para revisar ~/Library. Se comparan los identificadores con las apps instaladas en /Applications, ~/Applications y las apps del sistema."
            )
        } else if model.groups.isEmpty {
            EmptyStateView(
                symbol: "checkmark.seal",
                title: "No se encontraron residuos huérfanos",
                message: "Todo lo que hay en Library parece pertenecer a apps instaladas o al sistema."
            )
        } else {
            List {
                ForEach(model.visibleGroups) { group in
                    Section {
                        ForEach(group.items) { item in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { item.isSelected },
                                    set: { model.setItem(item.id, in: group.id, $0) }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                    .resizable()
                                    .frame(width: 18, height: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.url.path)
                                        .font(.callout)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    HStack(spacing: 6) {
                                        Text(item.category.rawValue)
                                        Text("·")
                                        Text(item.location)
                                        Text("·")
                                        Text("Modificado: " + Fmt.date(item.modified))
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(Fmt.bytes(item.size))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Button {
                                    AppScanner.revealInFinder([item.url])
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
                            Toggle("", isOn: Binding(
                                get: { group.allSelected },
                                set: { model.setGroup(group.id, $0) }
                            ))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            Image(systemName: group.byName ? "textformat" : "number")
                                .foregroundStyle(Theme.accent)
                            Text(group.title)
                                .font(.headline)
                            if group.byName {
                                CategoryBadge(text: "Por nombre, revisar", color: Theme.warning)
                            } else {
                                CategoryBadge(text: "Identificador sin app", color: Theme.olive)
                            }
                            Spacer()
                            Text("\(group.items.count) \(group.items.count == 1 ? "elemento" : "elementos") · \(Fmt.bytes(group.totalSize))")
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
                model.selectSafe()
            } label: {
                Label("Seleccionar todos los seguros", systemImage: "checkmark.shield")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("Marca los residuos detectados por identificador. Los detectados solo por nombre quedan desmarcados.")
            Button("Marcar todo") { model.selectAll(true) }
            Button("Limpiar selección") { model.selectAll(false) }
            Text("\(model.groups.count) grupos · \(Fmt.bytes(model.totalBytes)) en total")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(model.selectedItems.count) marcados")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(Fmt.bytes(model.selectedBytes))
                    .font(.headline)
                    .monospacedDigit()
            }
            Button {
                model.showPreview = true
            } label: {
                Label("Vista previa y enviar a la Papelera", systemImage: "trash")
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.selectedItems.isEmpty)
        }
        .padding(12)
    }
}
