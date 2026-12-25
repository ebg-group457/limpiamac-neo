import Foundation

/// Reglas de seguridad compartidas por todos los módulos.
/// Decide qué identificadores y rutas nunca se deben tocar.
enum SafetyRules {

    // MARK: Rutas base

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    static var userLibrary: URL { home.appendingPathComponent("Library", isDirectory: true) }

    static let systemLibrary = URL(fileURLWithPath: "/Library", isDirectory: true)

    /// Carpetas donde se buscan apps instaladas.
    static var appSearchRoots: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true)
        ]
    }

    // MARK: Identificadores de Apple

    /// true si el identificador pertenece a Apple o al sistema.
    static func isAppleIdentifier(_ identifier: String) -> Bool {
        let id = identifier.lowercased()
        if id.isEmpty { return false }
        if id == "com.apple" || id.hasPrefix("com.apple.") { return true }
        if id == "apple" || id.hasPrefix("apple.") { return true }
        if id.hasPrefix("group.com.apple") || id.hasPrefix("group.apple") { return true }
        if id.hasPrefix("systemgroup.com.apple") { return true }
        if id.hasPrefix("is.workflow.my.") { return false }
        // Contenedores de grupo con prefijo de equipo: "TEAMID.com.apple.xxx"
        let parts = id.split(separator: ".")
        if parts.count >= 3, parts[0].count == 10, parts[1] == "com", parts[2] == "apple" { return true }
        if parts.count >= 4, parts[0].count == 10, parts[1] == "group", parts[2] == "com", parts[3] == "apple" { return true }
        return false
    }

    // MARK: Nombres protegidos

    /// Componentes, carpetas y archivos del sistema o de datos personales que nunca se consideran residuos.
    static let protectedNames: Set<String> = {
        let names: [String] = [
            "clouddocs", "keychains", "mobilesync", "metadata", "coredata", "crashreporter",
            "diagnosticreports", "addressbook", "calendars", "mail", "messages", "safari",
            "finder", "dock", "windowserver", "icloud", "syncedpreferences", "biome",
            "suggestions", "tcc", "accounts", "identityservices", "sharing", "knowledge",
            "homekit", "passes", "passkit", "photos", "photolibraryservices", "spotlight",
            "launchservices", "preferences", "caches", "logs", "containers", "group containers",
            "application support", "coreservices", "systemconfiguration", "network", "security",
            "familycircled", "callhistorydb", "callhistorytransactions", "facetime", "reminders",
            "notes", "stickies", "differentialprivacy", "trial", "intelligenceplatform",
            "duetexpertd", "personalizationportrait", "statuskit", "shortcuts", "sirikit",
            "controlcenter", "notificationcenter", "fileprovider", "clouddocs", "mobile documents",
            "com.apple.bird", "cloudd", "assistant", "assistantd", "siri", "weather", "stocks",
            "maps", "music", "itunes", "tv", "podcasts", "books", "news", "app store", "appstore",
            "automator", "preview", "quicklook", "textedit", "terminal", "diskimages",
            "colorsync", "audio", "fonts", "input methods", "keyboard layouts", "services",
            "spelling", "dictionaries", "printers", "print", "cups", "bluetooth", "webkit",
            "httpstorages", "cookies", "saved application state", "application scripts",
            "launchagents", "launchdaemons", "privilegedhelpertools", "startupitems",
            "extensions", "frameworks", "components", "quicktime", "internet plug-ins",
            "screen savers", "widgets", "spotlight", "coresimulator", "developer", "xcode",
            "google", "microsoft", "mozilla", "adobe", "dropbox", "oracle", "java",
            "crashreporter", "autosave information", "syncedpreferences", "group containers",
            "animoji", "avatar", "avatars", "contacts", "contactsd", "calendar", "mail downloads",
            "desktop", "documents", "downloads", "library", "applications", "users", "shared",
            "default", "defaults", "system", "apple", "icloud drive", "cloudstorage"
        ]
        return Set(names)
    }()

    /// Prefijos de nombres que siempre se protegen.
    static let protectedPrefixes: [String] = [
        "com.apple.", "apple.", "group.com.apple", "systemgroup.com.apple", ".apple", "apple ",
        "icloud", "mobilesync", "crashreporter"
    ]

    /// Quita extensiones conocidas para comparar nombres.
    static func stripKnownExtensions(_ name: String) -> String {
        let lower = name
        let extensions = [".plist", ".savedstate", ".binarycookies", ".plist.lockfile", ".lockfile"]
        let l = lower.lowercased()
        for ext in extensions where l.hasSuffix(ext) {
            return String(lower.dropLast(ext.count))
        }
        return lower
    }

    /// true si el nombre de un archivo o carpeta corresponde a algo del sistema o protegido.
    static func isProtectedName(_ name: String) -> Bool {
        let base = stripKnownExtensions(name).lowercased()
        if base.isEmpty { return true }
        if base.hasPrefix(".") { return true }
        if isAppleIdentifier(base) { return true }
        if protectedNames.contains(base) { return true }
        for p in protectedPrefixes where base.hasPrefix(p) { return true }
        if base.contains("com.apple.") { return true }
        return false
    }

    /// true si alguna parte de la ruta es un componente protegido o de Apple.
    static func pathHasProtectedComponent(_ url: URL) -> Bool {
        let comps = url.standardizedFileURL.pathComponents
        for c in comps {
            let l = c.lowercased()
            if isAppleIdentifier(l) { return true }
            if l == "clouddocs" || l == "keychains" || l == "mobilesync" || l == "metadata" { return true }
            if l == "crashreporter" || l == "diagnosticreports" || l == "syncedpreferences" { return true }
            if l == "biome" || l == "mobile documents" || l == "cloudstorage" { return true }
        }
        return false
    }

    // MARK: Rutas que nunca se envían a la Papelera

    /// Rutas raíz que jamás se deben mover, aunque alguien las seleccione por error.
    static var forbiddenExactPaths: Set<String> {
        let h = home.standardizedFileURL.path
        var set: Set<String> = [
            "/", "/Applications", "/Library", "/System", "/Users", "/Volumes", "/private", "/usr",
            "/bin", "/sbin", "/etc", "/opt", "/cores", "/private/var", "/private/tmp", "/tmp",
            h, h + "/Library", h + "/Applications", h + "/Desktop", h + "/Documents", h + "/Downloads",
            h + "/Pictures", h + "/Movies", h + "/Music", h + "/Public"
        ]
        for lib in [userLibrary.path, systemLibrary.path] {
            let subs = [
                "Application Support", "Caches", "Preferences", "Containers", "Group Containers", "Logs",
                "Saved Application State", "LaunchAgents", "LaunchDaemons", "WebKit", "HTTPStorages",
                "Cookies", "Application Scripts", "Keychains", "Mail", "Messages", "Safari"
            ]
            for s in subs { set.insert(lib + "/" + s) }
        }
        return set
    }

    /// Motivo por el que una ruta no se puede enviar a la Papelera, o nil si sí se puede.
    static func trashBlockReason(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        if forbiddenExactPaths.contains(path) {
            return "Es una carpeta principal del sistema o del usuario."
        }
        if path.hasPrefix("/System/") || path == "/System" {
            return "Está dentro de /System, que pertenece a macOS."
        }
        if path.hasPrefix("/usr/") || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") || path.hasPrefix("/private/var/db/") {
            return "Es un archivo del sistema."
        }
        if pathHasProtectedComponent(url) {
            return "Pertenece a Apple o a un componente protegido del sistema."
        }
        let name = url.lastPathComponent
        if isAppleIdentifier(stripKnownExtensions(name)) {
            return "Pertenece a Apple o a un componente protegido del sistema."
        }
        // La propia app no se envía a la Papelera desde sí misma.
        if let own = Bundle.main.bundleURL.standardizedFileURL.path as String?,
           own.hasSuffix(".app"), path == own || path.hasPrefix(own + "/") {
            return "Es la propia app LimpiaMac Neo."
        }
        return nil
    }

    // MARK: Coincidencias de nombres

    /// Nombres demasiado genéricos para emparejar un archivo con una app solo por el nombre.
    static let genericAppNames: Set<String> = [
        "app", "apps", "helper", "updater", "update", "installer", "setup", "launcher", "client",
        "desktop", "agent", "service", "services", "manager", "player", "viewer", "editor",
        "browser", "tools", "tool", "utility", "utilities", "settings", "preferences", "data",
        "cache", "caches", "logs", "temp", "common", "shared", "default", "user", "users",
        "google", "microsoft", "adobe", "mozilla", "apple", "dropbox", "oracle", "java",
        "samsung", "logitech", "canon", "epson", "hp", "intel", "nvidia", "crashpad",
        "crashreporter", "squirrel", "electron", "sparkle", "autoupdate", "uninstall",
        "uninstaller", "assistant", "sync", "cloud", "drive", "mail", "chat", "notes",
        "music", "video", "photos", "photo", "camera", "print", "printer", "scanner"
    ]

    /// true si el nombre de la app es lo bastante distintivo para buscar coincidencias por nombre.
    static func isDistinctiveAppName(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.count < 4 { return false }
        if genericAppNames.contains(n) { return false }
        if isProtectedName(n) { return false }
        return true
    }
}
