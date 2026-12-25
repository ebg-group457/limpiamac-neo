import SwiftUI
import AppKit

enum UnusedFilter: String, CaseIterable, Identifiable {
    case threeMonths
    case sixMonths
    case twelveMonths
    case never
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .threeMonths: return "+3 meses"
        case .sixMonths: return "+6 meses"
        case .twelveMonths: return "+12 meses"
        case .never: return "Nunca abierta / sin fecha"
        case .all: return "Todas"
        }
    }

    var months: Int? {
        switch self {
        case .threeMonths: return 3
        case .sixMonths: return 6
        case .twelveMonths: return 12
        default: return nil
        }
    }
}

enum UnusedSort: String, CaseIterable, Identifiable {
    case size
    case unusedTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .size: return "Peso"
        case .unusedTime: return "Tiempo sin usar"
        }
    }
}

final class UnusedAppsViewModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var isLoading = false
    @Published var filter: UnusedFilter = .sixMonths
    @Published var sort: UnusedSort = .size
    @Published var searchText = ""
    /// App cuya vista previa de Papelera está abierta.
    @Published var previewApp: InstalledApp?

    private var token: CancelToken?

    var visibleApps: [InstalledApp] {
        let now = Date()
        var list = apps.filter { app in
            switch filter {
            case .all:
                return true
            case .never:
                return app.lastUsedLoaded && app.lastUsed == nil
            case .threeMonths, .sixMonths, .twelveMonths:
                guard let last = app.lastUsed, let months = filter.months else { return false }
                guard let limit = Calendar.current.date(byAdding: .month, value: -months, to: now) else { return false }
                return last < limit
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(q) }
        }
        switch sort {
        case .size:
            list.sort { ($0.size ?? -1) > ($1.size ?? -1) }
        case .unusedTime:
            list.sort { a, b in
                // Sin fecha = nunca abierta, va primero (más tiempo sin usar).
                let da = a.lastUsed ?? Date.distantPast
                let db = b.lastUsed ?? Date.distantPast
                if da != db { return da < db }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
        return list
    }

    var visibleBytes: Int64 { visibleApps.reduce(0) { $0 + ($1.size ?? 0) } }

    func load() {
        token?.cancel()
        let t = CancelToken()
        token = t
        isLoading = true
        DispatchQueue.global(qos: .userInitiated).async {
            var found = AppScanner.installedApps(cancel: t)
            for i in found.indices {
                if t.isCancelled { break }
                found[i].lastUsed = AppScanner.lastUsedDate(of: found[i].url)
                found[i].lastUsedLoaded = true
            }
            let loaded = found
            DispatchQueue.main.async {
                guard !t.isCancelled else { return }
                self.apps = loaded
            }
            for app in loaded {
                if t.isCancelled { return }
                let size = FileInfo.size(of: app.url, cancel: t)
                DispatchQueue.main.async {
                    if let i = self.apps.firstIndex(where: { $0.id == app.id }) {
                        self.apps[i].size = size
                    }
                }
            }
            DispatchQueue.main.async {
                if !t.isCancelled { self.isLoading = false }
            }
        }
    }

    func applyReport(_ report: TrashReport) {
        let trashed = Set(report.trashed.map { $0.standardizedFileURL.path })
        apps.removeAll { trashed.contains($0.url.standardizedFileURL.path) }
    }
}

struct UnusedAppsView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var model = UnusedAppsViewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                ModuleHeader(
                    title: "Apps sin usar",
                    subtitle: "Apps instaladas ordenadas por peso o por tiempo sin abrirse, según Spotlight.",
                    symbol: "clock.arrow.circlepath"
                )
                Button {
                    model.load()
                } label: {
                    Label("Actualizar", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)

            HStack(spacing: 12) {
                Picker("Sin usar", selection: $model.filter) {
                    ForEach(UnusedFilter.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 560)

                Picker("Ordenar por", selection: $model.sort) {
                    ForEach(UnusedSort.allCases) { s in
                        Text(s.title).tag(s)
                    }
                }
                .frame(width: 220)

                Spacer()

                TextField("Buscar", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 160)
            }
            .padding(.horizontal, 18)

            Divider()

            if model.apps.isEmpty && model.isLoading {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Leyendo apps y fechas de último uso…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleApps.isEmpty {
                EmptyStateView(
                    symbol: "checkmark.seal",
                    title: "No hay apps en este filtro",
                    message: "Prueba con otro periodo o con «Todas»."
                )
            } else {
                List(model.visibleApps) { app in
                    HStack(spacing: 12) {
                        AppIconView(url: app.url, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(app.name).font(.body.weight(.medium))
                                if app.isProtected {
                                    CategoryBadge(text: "Protegida", color: .secondary)
                                }
                            }
                            Text((app.bundleIdentifier ?? "Sin identificador") + " · " + app.versionLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(app.lastUsedLoaded ? Fmt.ago(app.lastUsed) : "Consultando…")
                                .font(.callout)
                            Text(app.lastUsed == nil ? "" : Fmt.date(app.lastUsed))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 190, alignment: .trailing)
                        SizeText(bytes: app.size)
                            .frame(width: 90, alignment: .trailing)

                        Menu {
                            Button {
                                AppScanner.revealInFinder([app.url])
                            } label: {
                                Label("Mostrar en Finder", systemImage: "folder")
                            }
                            Button {
                                appState.openUninstaller(for: app.url)
                            } label: {
                                Label("Abrir en el Desinstalador desde raíz", systemImage: "trash.slash")
                            }
                            .disabled(app.isProtected)
                            Divider()
                            Button(role: .destructive) {
                                model.previewApp = app
                            } label: {
                                Label("Enviar a la Papelera…", systemImage: "trash")
                            }
                            .disabled(app.isProtected)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .frame(width: 36)
                    }
                    .padding(.vertical, 4)
                    .contextMenu {
                        Button("Mostrar en Finder") { AppScanner.revealInFinder([app.url]) }
                        Button("Abrir en el Desinstalador desde raíz") { appState.openUninstaller(for: app.url) }
                            .disabled(app.isProtected)
                        Button("Enviar a la Papelera…") { model.previewApp = app }
                            .disabled(app.isProtected)
                    }
                }
                .listStyle(.inset)
            }

            Divider()
            HStack {
                if model.isLoading {
                    ProgressView().controlSize(.small)
                    Text("Calculando pesos…").font(.caption).foregroundStyle(.secondary)
                }
                Text("\(model.visibleApps.count) apps · \(Fmt.bytes(model.visibleBytes))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Para quitar también los archivos de la app en Library, usa «Abrir en el Desinstalador desde raíz».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .onAppear {
            if model.apps.isEmpty { model.load() }
        }
        .sheet(item: $model.previewApp) { app in
            TrashPreviewSheet(
                title: "Vista previa: enviar " + app.name + " a la Papelera",
                entries: [TrashEntry(url: app.url, size: app.size ?? 0, detail: "Aplicación · " + (app.bundleIdentifier ?? "Sin identificador"))],
                note: "Aquí solo se mueve la app. Sus archivos en Library se pueden limpiar luego con «Residuos huérfanos» o desde el Desinstalador antes de quitarla."
            ) { report in
                model.applyReport(report)
            }
        }
    }
}
