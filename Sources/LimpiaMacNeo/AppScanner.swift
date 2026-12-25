import Foundation
import AppKit
import CoreServices

/// Busca las apps instaladas y lee sus datos (nombre, versión, identificador, tamaño y último uso).
enum AppScanner {

    /// Apps de /Applications y ~/Applications (incluye subcarpetas como Utilidades).
    static func installedApps(cancel: CancelToken? = nil) -> [InstalledApp] {
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            SafetyRules.home.appendingPathComponent("Applications", isDirectory: true)
        ]
        return scanApps(in: roots, cancel: cancel)
    }

    /// Todas las apps conocidas, incluidas las de /System, para saber qué identificadores siguen instalados.
    static func allKnownApps(cancel: CancelToken? = nil) -> [InstalledApp] {
        scanApps(in: SafetyRules.appSearchRoots, cancel: cancel)
    }

    static func scanApps(in roots: [URL], cancel: CancelToken? = nil) -> [InstalledApp] {
        var seen = Set<String>()
        var result: [InstalledApp] = []
        for root in roots {
            guard FileInfo.isDirectory(root) else { continue }
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey],
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let url as URL in enumerator {
                if cancel?.isCancelled == true { return result }
                let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
                if v?.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }
                if url.pathExtension.lowercased() == "app" {
                    enumerator.skipDescendants()
                    let key = url.standardizedFileURL.path
                    if seen.insert(key).inserted, let app = readApp(at: url) {
                        result.append(app)
                    }
                }
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Lee una app concreta (por ejemplo, una elegida con el selector de archivos).
    static func readApp(at url: URL) -> InstalledApp? {
        guard url.pathExtension.lowercased() == "app" else { return nil }
        let info = FileInfo.infoPlist(ofApp: url) ?? [:]
        let fileName = url.deletingPathExtension().lastPathComponent
        let display = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? fileName
        let name = display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fileName : display
        let short = info["CFBundleShortVersionString"] as? String
        let build = info["CFBundleVersion"] as? String
        let version = short ?? build ?? ""
        let bid = (info["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let exe = info["CFBundleExecutable"] as? String
        return InstalledApp(
            url: url,
            name: name,
            version: version,
            bundleIdentifier: (bid?.isEmpty ?? true) ? nil : bid,
            executableName: exe,
            size: nil,
            lastUsed: nil
        )
    }

    /// Fecha de último uso según Spotlight (kMDItemLastUsedDate).
    static func lastUsedDate(of url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        guard let value = MDItemCopyAttribute(item, kMDItemLastUsedDate) else { return nil }
        if let date = value as? Date { return date }
        return nil
    }

    /// Ícono nativo de Finder para una ruta.
    static func icon(for url: URL) -> NSImage {
        NSWorkspace.shared.icon(forFile: url.path)
    }

    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}

/// Inventario de lo que sigue instalado, para detectar residuos huérfanos.
struct InstalledInventory {
    var bundleIdentifiers: Set<String> = []
    var names: Set<String> = []

    static func build(cancel: CancelToken? = nil) -> InstalledInventory {
        var inv = InstalledInventory()
        let apps = AppScanner.allKnownApps(cancel: cancel)
        for app in apps {
            if let bid = app.bundleIdentifier?.lowercased() {
                inv.bundleIdentifiers.insert(bid)
            }
            inv.names.insert(app.name.lowercased())
            inv.names.insert(app.url.deletingPathExtension().lastPathComponent.lowercased())
            if let exe = app.executableName?.lowercased() { inv.names.insert(exe) }
        }
        // Bundles dentro de las apps (frameworks, helpers, extensiones, login items) también cuentan como instalados.
        for app in apps {
            if cancel?.isCancelled == true { break }
            inv.addNestedBundles(in: app.url)
        }
        return inv
    }

    mutating func addNestedBundles(in appURL: URL) {
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: contents,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return }
        let bundleExtensions: Set<String> = ["app", "xpc", "appex", "framework", "bundle", "plugin", "qlgenerator", "prefpane", "systemextension"]
        var count = 0
        for case let url as URL in enumerator {
            count += 1
            if count > 20000 { break }
            let ext = url.pathExtension.lowercased()
            guard bundleExtensions.contains(ext) else { continue }
            enumerator.skipDescendants()
            if let info = FileInfo.infoPlist(ofBundle: url), let bid = info["CFBundleIdentifier"] as? String {
                bundleIdentifiers.insert(bid.lowercased())
            }
            names.insert(url.deletingPathExtension().lastPathComponent.lowercased())
        }
    }

    /// true si el identificador pertenece a una app instalada (o a uno de sus componentes).
    func isInstalled(identifier: String) -> Bool {
        let id = identifier.lowercased()
        if bundleIdentifiers.contains(id) { return true }
        for installed in bundleIdentifiers {
            if id.hasPrefix(installed + ".") { return true }
            if installed.hasPrefix(id + ".") { return true }
        }
        // Launch Services puede conocer apps instaladas en otras carpetas.
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            if FileInfo.exists(url) { return true }
        }
        return false
    }

    func isInstalled(name: String) -> Bool {
        names.contains(name.lowercased())
    }
}

extension FileInfo {
    static func infoPlist(ofBundle bundleURL: URL) -> [String: Any]? {
        let candidates = [
            bundleURL.appendingPathComponent("Contents/Info.plist"),
            bundleURL.appendingPathComponent("Resources/Info.plist"),
            bundleURL.appendingPathComponent("Info.plist")
        ]
        for c in candidates {
            if let data = try? Data(contentsOf: c),
               let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               let dict = obj as? [String: Any] {
                return dict
            }
        }
        return nil
    }
}
