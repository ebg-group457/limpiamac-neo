import Foundation

// MARK: - Cancelación

/// Bandera de cancelación segura entre hilos para los escaneos en segundo plano.
final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    func cancel() {
        lock.lock()
        flag = true
        lock.unlock()
    }
}

// MARK: - Formato

enum Fmt {
    static func bytes(_ value: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useKB, .useMB, .useGB, .useTB, .useBytes]
        f.includesUnit = true
        return f.string(fromByteCount: max(0, value))
    }

    static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_CO")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func date(_ date: Date?) -> String {
        guard let date else { return "Sin fecha" }
        return dateFormatter.string(from: date)
    }

    static func monthsSince(_ date: Date?, now: Date = Date()) -> Int? {
        guard let date else { return nil }
        let comps = Calendar.current.dateComponents([.month], from: date, to: now)
        return max(0, comps.month ?? 0)
    }

    static func ago(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Nunca abierta / sin fecha" }
        let days = Calendar.current.dateComponents([.day], from: date, to: now).day ?? 0
        if days <= 0 { return "Hoy" }
        if days == 1 { return "Ayer" }
        if days < 30 { return "Hace \(days) días" }
        let months = monthsSince(date, now: now) ?? 0
        if months < 12 { return months == 1 ? "Hace 1 mes" : "Hace \(months) meses" }
        let years = months / 12
        let rest = months % 12
        let y = years == 1 ? "1 año" : "\(years) años"
        if rest == 0 { return "Hace \(y)" }
        return "Hace \(y) y \(rest) \(rest == 1 ? "mes" : "meses")"
    }
}

// MARK: - Apps instaladas

struct InstalledApp: Identifiable, Hashable {
    let url: URL
    let name: String
    let version: String
    let bundleIdentifier: String?
    let executableName: String?
    var size: Int64?
    var lastUsed: Date?
    /// true cuando ya se consultó Spotlight para la fecha de último uso.
    var lastUsedLoaded: Bool = false

    var id: String { url.path }

    var isApple: Bool {
        SafetyRules.isAppleIdentifier(bundleIdentifier ?? "")
    }

    /// Apps dentro de /System no se pueden (ni se deben) mover.
    var isInSystemFolder: Bool {
        url.path.hasPrefix("/System/")
    }

    var isProtected: Bool { isApple || isInSystemFolder }

    var versionLabel: String {
        version.isEmpty ? "Sin versión" : "Versión \(version)"
    }
}

// MARK: - Archivos relacionados / residuos

enum FileCategory: String, CaseIterable, Hashable {
    case application = "Aplicación"
    case applicationSupport = "Application Support"
    case caches = "Caches"
    case preferences = "Preferences"
    case containers = "Containers"
    case groupContainers = "Group Containers"
    case logs = "Logs"
    case savedState = "Saved Application State"
    case launchAgents = "LaunchAgents"
    case launchDaemons = "LaunchDaemons"
    case webKit = "WebKit"
    case httpStorages = "HTTPStorages"
    case cookies = "Cookies"
    case applicationScripts = "Application Scripts"
    case other = "Otro"
}

enum MatchKind: String, Hashable {
    case appBundle = "La app"
    case bundleIdentifier = "Identificador exacto"
    case groupContainer = "Contenedor de grupo"
    case appName = "Nombre de la app"
}

struct RelatedItem: Identifiable, Hashable {
    let url: URL
    let category: FileCategory
    let location: String
    var size: Int64
    var modified: Date?
    let match: MatchKind
    var isSelected: Bool
    let isProtected: Bool

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

// MARK: - Residuos huérfanos

struct OrphanItem: Identifiable, Hashable {
    let url: URL
    let category: FileCategory
    let location: String
    var size: Int64
    var modified: Date?
    var isSelected: Bool

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

struct OrphanGroup: Identifiable, Hashable {
    /// Identificador huérfano (bundle ID) o nombre de carpeta.
    let key: String
    let title: String
    let byName: Bool
    var items: [OrphanItem]

    var id: String { key }
    var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedItems: [OrphanItem] { items.filter { $0.isSelected } }
    var allSelected: Bool { !items.isEmpty && items.allSatisfy { $0.isSelected } }
}

// MARK: - Duplicados

struct DuplicateFile: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let modified: Date?
    let created: Date?
    var isSelected: Bool = false

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var folder: String { url.deletingLastPathComponent().path }

    /// Fecha usada para decidir cuál es la copia más antigua o más reciente.
    var sortDate: Date { created ?? modified ?? Date.distantPast }
}

struct DuplicateGroup: Identifiable, Hashable {
    let hash: String
    let size: Int64
    var files: [DuplicateFile]

    var id: String { hash + "-\(size)" }
    var wastedSpace: Int64 { size * Int64(max(0, files.count - 1)) }
    var selectedCount: Int { files.filter { $0.isSelected }.count }
}

// MARK: - Papelera

struct TrashEntry: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let detail: String

    var id: String { url.path }
}

struct TrashFailure: Identifiable, Hashable {
    let url: URL
    let reason: String
    let permissionDenied: Bool

    var id: String { url.path }
}

struct TrashReport: Hashable {
    var trashed: [URL] = []
    var trashedBytes: Int64 = 0
    var failures: [TrashFailure] = []

    var permissionFailures: [TrashFailure] { failures.filter { $0.permissionDenied } }
}
