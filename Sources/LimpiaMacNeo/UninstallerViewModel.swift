import Foundation
import Combine

final class UninstallerViewModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    @Published var searchText = ""
    @Published var selectedAppID: String?
    @Published var isLoadingApps = false

    @Published var related: [RelatedItem] = []
    @Published var isScanningRelated = false
    @Published var relatedMessage = ""
    /// Muestra la vista previa antes de enviar a la Papelera.
    @Published var showPreview = false

    private var appsToken: CancelToken?
    private var relatedToken: CancelToken?
    private var sizesToken: CancelToken?

    var filteredApps: [InstalledApp] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || ($0.bundleIdentifier ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var selectedApp: InstalledApp? {
        guard let id = selectedAppID else { return nil }
        return apps.first { $0.id == id }
    }

    var selectedItems: [RelatedItem] {
        related.filter { $0.isSelected && !$0.isProtected }
    }

    var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.size }
    }

    func loadApps() {
        appsToken?.cancel()
        sizesToken?.cancel()
        let token = CancelToken()
        appsToken = token
        isLoadingApps = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AppScanner.installedApps(cancel: token)
            DispatchQueue.main.async {
                guard !token.isCancelled else { return }
                // Conserva apps agregadas a mano que no están en las carpetas estándar.
                let manual = self.apps.filter { existing in
                    !found.contains(where: { $0.id == existing.id })
                        && !existing.url.path.hasPrefix("/Applications/")
                        && !existing.url.path.hasPrefix(SafetyRules.home.appendingPathComponent("Applications").path + "/")
                }
                self.apps = (found + manual).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                self.isLoadingApps = false
                self.computeSizes(for: self.apps.map { $0.url }, token: token)
            }
        }
    }

    private func computeSizes(for urls: [URL], token: CancelToken) {
        sizesToken = token
        DispatchQueue.global(qos: .utility).async {
            for url in urls {
                if token.isCancelled { return }
                let size = FileInfo.size(of: url, cancel: token)
                DispatchQueue.main.async {
                    if let i = self.apps.firstIndex(where: { $0.url == url }) {
                        self.apps[i].size = size
                    }
                }
            }
        }
    }

    /// Agrega una app elegida con el selector (puede estar fuera de /Applications).
    func addApp(at url: URL) {
        guard let app = AppScanner.readApp(at: url) else { return }
        if !apps.contains(where: { $0.id == app.id }) {
            apps.append(app)
            apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let token = CancelToken()
            computeSizes(for: [app.url], token: token)
        }
        searchText = ""
        select(appID: app.id)
    }

    func select(appID: String?) {
        selectedAppID = appID
        related = []
        relatedMessage = ""
        relatedToken?.cancel()
        guard let id = appID, let app = apps.first(where: { $0.id == id }) else { return }
        scanRelated(for: app)
    }

    func scanRelated(for app: InstalledApp) {
        let token = CancelToken()
        relatedToken = token
        isScanningRelated = true
        let others = apps
        DispatchQueue.global(qos: .userInitiated).async {
            var all = others
            // Para evitar coincidencias por nombre con apps del sistema, se tienen en cuenta también.
            let known = AppScanner.allKnownApps(cancel: token)
            for k in known where !all.contains(where: { $0.id == k.id }) { all.append(k) }
            let items = RelatedFilesScanner.scan(app: app, otherApps: all, cancel: token)
            DispatchQueue.main.async {
                guard !token.isCancelled, self.selectedAppID == app.id else { return }
                self.related = items
                self.isScanningRelated = false
                if app.isProtected {
                    self.relatedMessage = "Esta app es de Apple o del sistema. Por seguridad, LimpiaMac Neo no la desinstala."
                } else if items.count <= 1 {
                    self.relatedMessage = "No se encontraron archivos asociados en Library. Puedes enviar solo la app a la Papelera."
                } else {
                    self.relatedMessage = ""
                }
            }
        }
    }

    func setSelected(_ itemID: String, _ value: Bool) {
        guard let i = related.firstIndex(where: { $0.id == itemID }) else { return }
        guard !related[i].isProtected else { return }
        related[i].isSelected = value
    }

    func selectAll(_ value: Bool) {
        for i in related.indices where !related[i].isProtected {
            related[i].isSelected = value
        }
    }

    /// Marca la app y todos sus residuos seguros (coincidencias por identificador).
    /// Las coincidencias débiles por nombre quedan como estén, para revisarlas a mano.
    func selectSafeItems() {
        for i in related.indices where !related[i].isProtected {
            if related[i].match != .appName {
                related[i].isSelected = true
            }
        }
    }

    /// Residuos seguros: la app y las coincidencias por identificador o contenedor de grupo.
    var safeItems: [RelatedItem] {
        related.filter { !$0.isProtected && $0.match != .appName }
    }

    /// Coincidencias débiles por nombre.
    var weakItems: [RelatedItem] {
        related.filter { !$0.isProtected && $0.match == .appName }
    }

    var selectionSummary: String {
        let safe = safeItems.count
        let selectedSafe = safeItems.filter { $0.isSelected }.count
        let weak = weakItems.count
        let selectedWeak = weakItems.filter { $0.isSelected }.count
        var text = "Marcados \(selectedSafe) de \(safe) elementos seguros (la app y sus residuos por identificador)."
        if weak > 0 {
            text += " Hay \(weak) \(weak == 1 ? "coincidencia" : "coincidencias") por nombre; \(selectedWeak) \(selectedWeak == 1 ? "marcada" : "marcadas"). Revísalas antes de marcarlas."
        }
        return text
    }

    func trashEntries() -> [TrashEntry] {
        selectedItems.map { item in
            TrashEntry(
                url: item.url,
                size: item.size,
                detail: item.category.rawValue + " · " + item.match.rawValue + " · " + item.location
            )
        }
    }

    /// Quita de las listas lo que sí llegó a la Papelera.
    func applyReport(_ report: TrashReport) {
        let trashed = Set(report.trashed.map { $0.standardizedFileURL.path })
        guard !trashed.isEmpty else { return }
        let appTrashed = selectedApp.map { trashed.contains($0.url.standardizedFileURL.path) } ?? false
        related.removeAll { trashed.contains($0.url.standardizedFileURL.path) }
        apps.removeAll { trashed.contains($0.url.standardizedFileURL.path) }
        if appTrashed {
            selectedAppID = nil
            related = []
        }
    }
}
