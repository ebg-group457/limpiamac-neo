import Foundation

/// Utilidades de sistema de archivos de solo lectura (tamaños, fechas, listados).
enum FileInfo {

    static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey, .creationDateKey
    ]

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        let ok = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        return ok && isDir.boolValue
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
        return v?.isSymbolicLink ?? false
    }

    static func modifiedDate(_ url: URL) -> Date? {
        let v = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return v?.contentModificationDate
    }

    /// Tamaño en disco (asignado) de un archivo o de todo el contenido de una carpeta.
    /// No sigue enlaces simbólicos.
    static func size(of url: URL, cancel: CancelToken? = nil) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        if values.isSymbolicLink == true { return 0 }

        if !isDirectory(url) {
            return Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }

        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let item as URL in enumerator {
            if cancel?.isCancelled == true { break }
            guard let v = try? item.resourceValues(forKeys: keys) else { continue }
            if v.isSymbolicLink == true { continue }
            if v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
            }
        }
        return total
    }

    /// Hijos directos de una carpeta (sin ocultos especiales del sistema de archivos).
    static func children(of url: URL) -> [URL] {
        guard let list = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: []
        ) else { return [] }
        return list.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Lee un Info.plist de un bundle .app.
    static func infoPlist(ofApp appURL: URL) -> [String: Any]? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL) else { return nil }
        let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return obj as? [String: Any]
    }
}
