import Foundation
import CryptoKit

/// Busca archivos duplicados exactos: primero por tamaño y luego por SHA-256.
enum DuplicateScanner {

    struct Progress {
        var phase: Int
        var message: String
        var processed: Int
        var total: Int
    }

    static let skippedPackageExtensions: Set<String> = [
        "app", "bundle", "photoslibrary", "framework", "plugin", "kext", "appex", "xpc",
        "photolibrary", "migratedphotolibrary", "imovielibrary", "theater", "tvlibrary",
        "musiclibrary", "fcpbundle", "logicx", "band", "rtfd", "pages", "numbers", "key",
        "sparsebundle", "xcassets", "xcodeproj", "xcworkspace", "playground"
    ]

    /// Fase 1: recorre las carpetas y agrupa por tamaño exacto en bytes.
    static func groupBySize(folders: [URL], progress: @escaping (Progress) -> Void, cancel: CancelToken) -> [Int64: [DuplicateFile]] {
        var bySize: [Int64: [DuplicateFile]] = [:]
        var seen = Set<String>()
        var visited = 0
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
            .fileSizeKey, .contentModificationDateKey, .creationDateKey
        ]

        for folder in folders {
            if cancel.isCancelled { break }
            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            for case let url as URL in enumerator {
                if cancel.isCancelled { break }
                visited += 1
                if visited % 200 == 0 {
                    progress(Progress(phase: 1, message: "Revisando archivos…", processed: visited, total: 0))
                }
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isSymbolicLink == true {
                    if v.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                if v.isDirectory == true {
                    if v.isPackage == true || skippedPackageExtensions.contains(url.pathExtension.lowercased()) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard v.isRegularFile == true else { continue }
                let name = url.lastPathComponent
                if name == ".DS_Store" || name.lowercased() == "icon\r" { continue }
                let size = Int64(v.fileSize ?? 0)
                if size <= 0 { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let file = DuplicateFile(
                    url: url,
                    size: size,
                    modified: v.contentModificationDate,
                    created: v.creationDate
                )
                bySize[size, default: []].append(file)
            }
        }
        progress(Progress(phase: 1, message: "Archivos revisados: \(visited)", processed: visited, total: visited))
        return bySize.filter { $0.value.count > 1 }
    }

    /// Fase 2: calcula SHA-256 solo para los archivos que comparten tamaño.
    static func hashGroups(sizeGroups: [Int64: [DuplicateFile]], progress: @escaping (Progress) -> Void, cancel: CancelToken) -> [DuplicateGroup] {
        let candidates = sizeGroups.values.flatMap { $0 }
        let total = candidates.count
        var processed = 0
        var result: [DuplicateGroup] = []

        for (size, files) in sizeGroups.sorted(by: { $0.key > $1.key }) {
            if cancel.isCancelled { break }
            var byHash: [String: [DuplicateFile]] = [:]
            for file in files {
                if cancel.isCancelled { break }
                processed += 1
                if processed % 5 == 0 || processed == total {
                    progress(Progress(phase: 2, message: "Comparando contenido: \(file.name)", processed: processed, total: total))
                }
                guard let hash = sha256(of: file.url, cancel: cancel) else { continue }
                byHash[hash, default: []].append(file)
            }
            for (hash, same) in byHash where same.count > 1 {
                let sorted = same.sorted { $0.sortDate < $1.sortDate }
                result.append(DuplicateGroup(hash: hash, size: size, files: sorted))
            }
        }
        return result.sorted { $0.wastedSpace > $1.wastedSpace }
    }

    /// SHA-256 por streaming en bloques de 64 KB.
    static func sha256(of url: URL, cancel: CancelToken? = nil) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 64 * 1024
        while true {
            if cancel?.isCancelled == true { return nil }
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: chunkSize)
            } catch {
                return nil
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Selección inteligente

    enum KeepRule {
        case oldest
        case newest
    }

    /// Marca todas las copias menos una (la más antigua o la más reciente). Siempre queda al menos una sin marcar.
    static func apply(_ rule: KeepRule, to group: DuplicateGroup) -> DuplicateGroup {
        var g = group
        guard g.files.count > 1 else {
            for i in g.files.indices { g.files[i].isSelected = false }
            return g
        }
        let keepIndex: Int
        switch rule {
        case .oldest:
            keepIndex = g.files.indices.min { a, b in
                if g.files[a].sortDate != g.files[b].sortDate { return g.files[a].sortDate < g.files[b].sortDate }
                return g.files[a].url.path < g.files[b].url.path
            } ?? 0
        case .newest:
            keepIndex = g.files.indices.max { a, b in
                if g.files[a].sortDate != g.files[b].sortDate { return g.files[a].sortDate < g.files[b].sortDate }
                return g.files[a].url.path < g.files[b].url.path
            } ?? 0
        }
        for i in g.files.indices { g.files[i].isSelected = (i != keepIndex) }
        return g
    }

    static func clearSelection(_ group: DuplicateGroup) -> DuplicateGroup {
        var g = group
        for i in g.files.indices { g.files[i].isSelected = false }
        return g
    }

    /// true si se puede marcar ese archivo sin dejar el grupo sin ninguna copia.
    static func canSelect(fileID: String, in group: DuplicateGroup) -> Bool {
        guard let file = group.files.first(where: { $0.id == fileID }) else { return false }
        if file.isSelected { return true }
        let unselected = group.files.filter { !$0.isSelected }.count
        return unselected > 1
    }

    /// Garantiza que en cada grupo quede al menos una copia sin marcar.
    static func enforceKeepOne(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        groups.map { group in
            var g = group
            if !g.files.isEmpty, g.files.allSatisfy({ $0.isSelected }) {
                let keep = apply(.oldest, to: g)
                g = keep
            }
            return g
        }
    }
}
