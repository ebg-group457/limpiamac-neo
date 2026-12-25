import Foundation

/// Detecta restos de apps que ya no están instaladas.
enum OrphanScanner {

    struct Options {
        var includeSystemLibrary: Bool = false
        /// Incluir carpetas con nombre de app (no identificador) que no corresponden a ninguna app instalada.
        var includeNameMatches: Bool = true
    }

    static func scan(options: Options, progress: @escaping (String) -> Void, cancel: CancelToken) -> [OrphanGroup] {
        progress("Revisando las apps instaladas…")
        let inventory = InstalledInventory.build(cancel: cancel)
        if cancel.isCancelled { return [] }

        var groups: [String: OrphanGroup] = [:]
        let locations = RelatedFilesScanner.locations().filter { location in
            options.includeSystemLibrary || location.url.path.hasPrefix(SafetyRules.userLibrary.path)
        }

        for location in locations {
            if cancel.isCancelled { break }
            guard FileInfo.isDirectory(location.url) else { continue }
            progress("Revisando " + location.label + "…")
            for child in FileInfo.children(of: location.url) {
                if cancel.isCancelled { break }
                let entryName = child.lastPathComponent
                if entryName == ".DS_Store" || entryName == ".localized" { continue }
                if SafetyRules.isProtectedName(entryName) { continue }
                if SafetyRules.pathHasProtectedComponent(child) { continue }
                if FileInfo.isSymbolicLink(child) { continue }

                guard let candidate = classify(entryName: entryName, category: location.category, options: options) else { continue }

                switch candidate {
                case .identifier(let identifier):
                    if SafetyRules.isAppleIdentifier(identifier) { continue }
                    if inventory.isInstalled(identifier: identifier) { continue }
                    // Si Launch Services lo asocia a otra app instalada por prefijo, ya se revisó arriba.
                    let key = identifier.lowercased()
                    append(&groups, key: key, title: identifier, byName: false, child: child, location: location, cancel: cancel)
                case .name(let name):
                    if inventory.isInstalled(name: name) { continue }
                    if inventory.bundleIdentifiers.contains(where: { $0.hasSuffix("." + name.lowercased()) }) { continue }
                    let key = "nombre:" + name.lowercased()
                    append(&groups, key: key, title: name, byName: true, child: child, location: location, cancel: cancel)
                }
            }
        }

        return groups.values.sorted {
            if $0.totalSize != $1.totalSize { return $0.totalSize > $1.totalSize }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private static func append(
        _ groups: inout [String: OrphanGroup],
        key: String,
        title: String,
        byName: Bool,
        child: URL,
        location: LibraryLocation,
        cancel: CancelToken
    ) {
        let item = OrphanItem(
            url: child,
            category: location.category,
            location: location.label,
            size: FileInfo.size(of: child, cancel: cancel),
            modified: FileInfo.modifiedDate(child),
            // Los restos detectados solo por nombre quedan desmarcados por prudencia.
            isSelected: !byName
        )
        if var g = groups[key] {
            if !g.items.contains(where: { $0.url.path == child.path }) {
                g.items.append(item)
            }
            groups[key] = g
        } else {
            groups[key] = OrphanGroup(key: key, title: title, byName: byName, items: [item])
        }
    }

    enum Candidate: Equatable {
        case identifier(String)
        case name(String)
    }

    /// Decide si un elemento parece pertenecer a una app y devuelve su identificador o nombre.
    static func classify(entryName: String, category: FileCategory, options: Options) -> Candidate? {
        var base = SafetyRules.stripKnownExtensions(entryName)

        // Preferencias de ByHost: "identificador.UUID"
        if let stripped = stripByHostUUID(base) { base = stripped }

        if let identifier = bundleIdentifier(from: base) {
            return .identifier(identifier)
        }

        guard options.includeNameMatches else { return nil }
        // Coincidencias por nombre solo en carpetas donde las apps suelen usar su nombre.
        let nameCategories: Set<FileCategory> = [.applicationSupport, .caches, .logs]
        guard nameCategories.contains(category) else { return nil }
        guard SafetyRules.isDistinctiveAppName(base) else { return nil }
        // Evitar nombres raros con caracteres de control o demasiado largos.
        if base.count > 60 { return nil }
        return .name(base)
    }

    /// Extrae un identificador tipo bundle ID de un nombre de archivo, quitando prefijos de equipo o "group.".
    static func bundleIdentifier(from base: String) -> String? {
        let lower = base.lowercased()
        guard looksLikeBundleIdentifier(lower) else { return nil }
        var parts = lower.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return nil }
        if parts.contains(where: { $0.isEmpty }) { return nil }

        // Prefijo de equipo (10 caracteres alfanuméricos) en Group Containers.
        if parts.count >= 3, parts[0].count == 10, parts[0].allSatisfy({ $0.isLetter || $0.isNumber }),
           parts[0].contains(where: { $0.isNumber }) || parts[1] == "group" || parts[1] == "com" {
            parts.removeFirst()
        }
        if parts.first == "group" || parts.first == "systemgroup" {
            parts.removeFirst()
        }
        guard parts.count >= 2 else { return nil }
        let identifier = parts.joined(separator: ".")
        // Un identificador real empieza por un dominio invertido (com, org, net, io, etc.).
        let tld = parts[0]
        if tld.count < 2 || tld.count > 12 { return nil }
        return identifier
    }

    static func looksLikeBundleIdentifier(_ s: String) -> Bool {
        guard s.contains(".") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-_")
        if s.unicodeScalars.contains(where: { !allowed.contains($0) }) { return false }
        if s.hasPrefix(".") || s.hasSuffix(".") { return false }
        return true
    }

    static func stripByHostUUID(_ base: String) -> String? {
        // ByHost: "identificador.UUID", donde el UUID es 8-4-4-4-12 separado por guiones.
        let parts = base.split(separator: ".")
        guard parts.count >= 3, let last = parts.last else { return nil }
        if UUID(uuidString: String(last)) != nil {
            return parts.dropLast().joined(separator: ".")
        }
        return nil
    }
}
