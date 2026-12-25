import Foundation

/// Ubicación de Library donde se buscan archivos de una app.
struct LibraryLocation: Hashable {
    let category: FileCategory
    let url: URL
    let label: String
    /// Si se permiten coincidencias por nombre de la app en esta carpeta.
    let allowsNameMatch: Bool
}

/// Busca los archivos asociados a una app en ~/Library y /Library.
enum RelatedFilesScanner {

    static func locations() -> [LibraryLocation] {
        let user = SafetyRules.userLibrary
        let system = SafetyRules.systemLibrary
        var list: [LibraryLocation] = []

        func add(_ category: FileCategory, _ base: URL, _ sub: String, _ label: String, nameMatch: Bool) {
            list.append(LibraryLocation(
                category: category,
                url: base.appendingPathComponent(sub, isDirectory: true),
                label: label,
                allowsNameMatch: nameMatch
            ))
        }

        add(.applicationSupport, user, "Application Support", "~/Library/Application Support", nameMatch: true)
        add(.caches, user, "Caches", "~/Library/Caches", nameMatch: true)
        add(.preferences, user, "Preferences", "~/Library/Preferences", nameMatch: false)
        add(.preferences, user, "Preferences/ByHost", "~/Library/Preferences/ByHost", nameMatch: false)
        add(.containers, user, "Containers", "~/Library/Containers", nameMatch: false)
        add(.groupContainers, user, "Group Containers", "~/Library/Group Containers", nameMatch: false)
        add(.logs, user, "Logs", "~/Library/Logs", nameMatch: true)
        add(.savedState, user, "Saved Application State", "~/Library/Saved Application State", nameMatch: false)
        add(.launchAgents, user, "LaunchAgents", "~/Library/LaunchAgents", nameMatch: false)
        add(.webKit, user, "WebKit", "~/Library/WebKit", nameMatch: true)
        add(.httpStorages, user, "HTTPStorages", "~/Library/HTTPStorages", nameMatch: false)
        add(.cookies, user, "Cookies", "~/Library/Cookies", nameMatch: false)
        add(.applicationScripts, user, "Application Scripts", "~/Library/Application Scripts", nameMatch: false)

        add(.applicationSupport, system, "Application Support", "/Library/Application Support", nameMatch: true)
        add(.caches, system, "Caches", "/Library/Caches", nameMatch: true)
        add(.preferences, system, "Preferences", "/Library/Preferences", nameMatch: false)
        add(.logs, system, "Logs", "/Library/Logs", nameMatch: true)
        add(.launchAgents, system, "LaunchAgents", "/Library/LaunchAgents", nameMatch: false)
        add(.launchDaemons, system, "LaunchDaemons", "/Library/LaunchDaemons", nameMatch: false)
        add(.applicationScripts, system, "Application Scripts", "/Library/Application Scripts", nameMatch: false)

        return list
    }

    /// Devuelve la app misma (marcada) y todos sus archivos asociados.
    static func scan(app: InstalledApp, otherApps: [InstalledApp], cancel: CancelToken? = nil) -> [RelatedItem] {
        var items: [RelatedItem] = []

        let appProtected = app.isProtected
        items.append(RelatedItem(
            url: app.url,
            category: .application,
            location: app.url.deletingLastPathComponent().path,
            size: app.size ?? FileInfo.size(of: app.url, cancel: cancel),
            modified: FileInfo.modifiedDate(app.url),
            match: .appBundle,
            isSelected: !appProtected,
            isProtected: appProtected
        ))

        // Las apps de Apple o del sistema no se desinstalan desde aquí.
        if appProtected { return items }

        let bid = app.bundleIdentifier?.lowercased()
        let candidateNames = nameCandidates(for: app, otherApps: otherApps)

        var seen = Set<String>()
        for location in locations() {
            if cancel?.isCancelled == true { break }
            guard FileInfo.isDirectory(location.url) else { continue }
            for child in FileInfo.children(of: location.url) {
                if cancel?.isCancelled == true { break }
                let entryName = child.lastPathComponent
                if SafetyRules.isProtectedName(entryName) { continue }
                if SafetyRules.pathHasProtectedComponent(child) { continue }

                guard let kind = matchKind(
                    entryName: entryName,
                    bundleIdentifier: bid,
                    names: location.allowsNameMatch ? candidateNames : [],
                    isGroupContainer: location.category == .groupContainers
                ) else { continue }

                // Si el nombre coincide con el identificador de otra app instalada, no se toca.
                if kind == .appName, belongsToOtherInstalledApp(entryName: entryName, app: app, otherApps: otherApps) {
                    continue
                }

                let path = child.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }

                items.append(RelatedItem(
                    url: child,
                    category: location.category,
                    location: location.label,
                    size: FileInfo.size(of: child, cancel: cancel),
                    modified: FileInfo.modifiedDate(child),
                    match: kind,
                    // Las coincidencias por nombre son menos seguras: quedan desmarcadas para que el usuario las revise.
                    isSelected: kind != .appName,
                    isProtected: false
                ))
            }
        }
        return items
    }

    /// Nombres de la app que se pueden usar para coincidencias, solo si son distintivos y únicos.
    static func nameCandidates(for app: InstalledApp, otherApps: [InstalledApp]) -> Set<String> {
        var names = Set<String>()
        let fileName = app.url.deletingPathExtension().lastPathComponent
        for candidate in [app.name, fileName, app.executableName ?? ""] {
            let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SafetyRules.isDistinctiveAppName(c) else { continue }
            let lower = c.lowercased()
            let usedByOther = otherApps.contains { other in
                guard other.url.standardizedFileURL.path != app.url.standardizedFileURL.path else { return false }
                if other.name.lowercased() == lower { return true }
                if other.url.deletingPathExtension().lastPathComponent.lowercased() == lower { return true }
                if (other.executableName ?? "").lowercased() == lower { return true }
                return false
            }
            if !usedByOther { names.insert(lower) }
        }
        return names
    }

    static func belongsToOtherInstalledApp(entryName: String, app: InstalledApp, otherApps: [InstalledApp]) -> Bool {
        let base = SafetyRules.stripKnownExtensions(entryName).lowercased()
        for other in otherApps where other.url.standardizedFileURL.path != app.url.standardizedFileURL.path {
            if let obid = other.bundleIdentifier?.lowercased(), obid == base { return true }
        }
        return false
    }

    /// Determina si un archivo o carpeta pertenece a la app.
    static func matchKind(entryName: String, bundleIdentifier: String?, names: Set<String>, isGroupContainer: Bool) -> MatchKind? {
        let base = SafetyRules.stripKnownExtensions(entryName).lowercased()

        if let bid = bundleIdentifier, !bid.isEmpty, bid.contains(".") {
            if base == bid { return .bundleIdentifier }
            if base.hasPrefix(bid + ".") { return .bundleIdentifier }
            // ByHost: "com.empresa.app.<UUID>.plist"; Group Containers: "TEAMID.com.empresa.app" o "group.com.empresa.app"
            if containsBounded(base, bid) {
                return isGroupContainer ? .groupContainer : .bundleIdentifier
            }
        }

        if names.contains(base) { return .appName }
        return nil
    }

    /// true si el identificador aparece dentro del nombre, delimitado por puntos u otros separadores.
    static func containsBounded(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty else { return false }
        var searchStart = haystack.startIndex
        while let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            let beforeOK: Bool
            if range.lowerBound == haystack.startIndex {
                beforeOK = true
            } else {
                let prev = haystack[haystack.index(before: range.lowerBound)]
                beforeOK = prev == "." || prev == " " || prev == "_"
            }
            let afterOK: Bool
            if range.upperBound == haystack.endIndex {
                afterOK = true
            } else {
                let next = haystack[range.upperBound]
                afterOK = next == "." || next == " " || next == "_"
            }
            if beforeOK && afterOK { return true }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }
}
