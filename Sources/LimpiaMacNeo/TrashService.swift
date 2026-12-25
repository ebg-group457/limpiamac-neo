import Foundation

/// Único punto de la app que "elimina" algo: siempre moviendo a la Papelera de macOS.
/// Así todo se puede recuperar desde la Papelera mientras no se vacíe.
enum TrashService {

    static func moveToTrash(_ entries: [TrashEntry]) -> TrashReport {
        var report = TrashReport()
        var seen = Set<String>()
        let fm = FileManager.default

        for entry in entries {
            let url = entry.url
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }

            if let reason = SafetyRules.trashBlockReason(for: url) {
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: false))
                continue
            }
            guard fm.fileExists(atPath: path) || FileInfo.isSymbolicLink(url) else {
                report.failures.append(TrashFailure(url: url, reason: "Ya no existe en esa ruta.", permissionDenied: false))
                continue
            }
            do {
                var resulting: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resulting)
                report.trashed.append(url)
                report.trashedBytes += entry.size
            } catch {
                let ns = error as NSError
                let denied = isPermissionError(ns)
                let reason = denied
                    ? "macOS no dio permiso para moverlo. Suele pasar con elementos de /Library."
                    : ns.localizedDescription
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: denied))
            }
        }
        return report
    }

    static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain {
            if error.code == NSFileWriteNoPermissionError || error.code == NSFileReadNoPermissionError {
                return true
            }
        }
        if error.domain == NSPOSIXErrorDomain {
            if error.code == Int(EPERM) || error.code == Int(EACCES) { return true }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError, underlying !== error {
            return isPermissionError(underlying)
        }
        return false
    }
}

/// Detecta si la app tiene Acceso total al disco (Full Disk Access).
enum FullDiskAccessChecker {

    enum Status {
        case granted
        case denied
        case unknown

        var label: String {
            switch self {
            case .granted: return "Acceso total al disco: concedido"
            case .denied: return "Acceso total al disco: no concedido"
            case .unknown: return "Acceso total al disco: no se pudo comprobar"
            }
        }
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    static let settingsURLModern = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!

    /// Intenta leer carpetas protegidas por TCC. Si alguna se puede leer, hay acceso total.
    static func check() -> Status {
        let home = SafetyRules.home
        let protectedPaths: [URL] = [
            home.appendingPathComponent("Library/Safari"),
            home.appendingPathComponent("Library/Mail"),
            home.appendingPathComponent("Library/Messages"),
            home.appendingPathComponent("Library/HomeKit"),
            home.appendingPathComponent("Library/Suggestions"),
            home.appendingPathComponent("Library/Containers/com.apple.Safari"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC")
        ]
        var sawDenied = false
        for url in protectedPaths {
            switch probe(url) {
            case .granted: return .granted
            case .denied: sawDenied = true
            case .unknown: continue
            }
        }
        return sawDenied ? .denied : .unknown
    }

    private static func probe(_ url: URL) -> Status {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return .unknown }
        if isDir.boolValue {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
                return .granted
            } catch {
                return isDenied(error) ? .denied : .unknown
            }
        } else {
            do {
                let handle = try FileHandle(forReadingFrom: url)
                try? handle.close()
                return .granted
            } catch {
                return isDenied(error) ? .denied : .unknown
            }
        }
    }

    private static func isDenied(_ error: Error) -> Bool {
        let ns = error as NSError
        if TrashService.isPermissionError(ns) { return true }
        // Algunos accesos bloqueados por TCC llegan como "Operation not permitted".
        let text = ns.localizedDescription.lowercased()
        return text.contains("not permitted") || text.contains("permission") || text.contains("permiso")
    }
}

// MARK: - Papelera con permisos de administrador

extension TrashService {

    static let adminCancelledMessage = "Cancelaste la solicitud de contraseña de administrador."

    /// Escapa una ruta para POSIX sh con comillas simples: '...' y cada ' se vuelve '\''.
    static func posixQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Escapa un texto para meterlo dentro de una cadena de AppleScript entre comillas dobles.
    static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    /// true si la ruta es un .plist directo dentro de /Library/LaunchDaemons/.
    static func isSystemLaunchDaemon(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        let prefix = "/Library/LaunchDaemons/"
        guard path.hasPrefix(prefix) else { return false }
        let rest = String(path.dropFirst(prefix.count))
        guard !rest.isEmpty, !rest.contains("/") else { return false }
        return rest.lowercased().hasSuffix(".plist")
    }

    struct AdminPlan {
        var allowed: [URL] = []
        var blocked: [TrashFailure] = []
    }

    /// Vuelve a validar cada ruta antes de pedir permisos de administrador.
    static func planAdminTrash(_ urls: [URL], fileManager: FileManager = .default) -> AdminPlan {
        var plan = AdminPlan()
        var seen = Set<String>()
        for url in urls {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { continue }
            if let reason = SafetyRules.trashBlockReason(for: url) {
                plan.blocked.append(TrashFailure(url: url, reason: reason, permissionDenied: false))
                continue
            }
            if path.contains("\n") || path.contains("\r") || path.contains("\0") {
                plan.blocked.append(TrashFailure(url: url, reason: "La ruta tiene caracteres que no se pueden procesar de forma segura.", permissionDenied: false))
                continue
            }
            guard fileManager.fileExists(atPath: path) || FileInfo.isSymbolicLink(url) else {
                plan.blocked.append(TrashFailure(url: url, reason: "Ya no existe en esa ruta.", permissionDenied: false))
                continue
            }
            plan.allowed.append(url)
        }
        return plan
    }

    /// Nombre libre dentro de la Papelera: si ya existe, agrega un sufijo numérico antes de la extensión.
    static func uniqueTrashDestination(for source: URL, in trash: URL, reserved: inout Set<String>, fileManager: FileManager = .default) -> URL {
        let name = source.lastPathComponent
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : ns.deletingPathExtension

        func taken(_ candidate: URL) -> Bool {
            if reserved.contains(candidate.path) { return true }
            if fileManager.fileExists(atPath: candidate.path) { return true }
            // Un enlace simbólico roto también ocupa el nombre.
            if (try? fileManager.destinationOfSymbolicLink(atPath: candidate.path)) != nil { return true }
            return false
        }

        var candidate = trash.appendingPathComponent(name)
        var counter = 1
        while taken(candidate) {
            let newName = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            candidate = trash.appendingPathComponent(newName)
            counter += 1
        }
        reserved.insert(candidate.path)
        return candidate
    }

    /// Construye el script POSIX que mueve cada elemento a la Papelera del usuario y le devuelve la propiedad.
    static func adminShellScript(sources: [URL], destinations: [URL], trashDirectory: URL, uid: uid_t, gid: gid_t) -> String {
        var lines: [String] = []
        let trash = posixQuote(trashDirectory.path)
        lines.append("mkdir -p \(trash)")
        lines.append("chown \(uid):\(gid) \(trash) 2>/dev/null || true")
        for (index, pair) in zip(sources, destinations).enumerated() {
            let src = posixQuote(pair.0.standardizedFileURL.path)
            let dst = posixQuote(pair.1.path)
            if isSystemLaunchDaemon(pair.0) {
                lines.append("/bin/launchctl bootout system \(src) 2>/dev/null || true")
            }
            lines.append("if [ ! -e \(src) ] && [ ! -L \(src) ]; then")
            lines.append("  echo 'MISSING \(index)'")
            lines.append("elif [ -e \(dst) ] || [ -L \(dst) ]; then")
            lines.append("  echo 'EXISTS \(index)'")
            lines.append("elif /bin/mv \(src) \(dst); then")
            lines.append("  /usr/sbin/chown -R -h \(uid):\(gid) \(dst) 2>/dev/null || /usr/sbin/chown -R \(uid):\(gid) \(dst) 2>/dev/null || true")
            lines.append("  echo 'OK \(index)'")
            lines.append("else")
            lines.append("  echo 'FAIL \(index)'")
            lines.append("fi")
        }
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// AppleScript que ejecuta el script con privilegios de administrador (pide la contraseña una sola vez).
    static func adminAppleScript(shellScript: String) -> String {
        "do shell script \"" + appleScriptEscape(shellScript) + "\" with administrator privileges"
    }

    /// Mueve a la Papelera del usuario los elementos que fallaron por permisos, pidiendo la contraseña de administrador una sola vez.
    /// Nunca borra: solo mueve (mv) a <home del usuario>/.Trash.
    static func moveToTrashWithAdminPrivileges(_ urls: [URL], sizes: [String: Int64] = [:]) -> TrashReport {
        var report = TrashReport()
        let plan = planAdminTrash(urls)
        report.failures.append(contentsOf: plan.blocked)
        guard !plan.allowed.isEmpty else { return report }

        let fm = FileManager.default
        // Ruta real del home del usuario actual. No usar $HOME: bajo root puede ser /var/root.
        let userHome = fm.homeDirectoryForCurrentUser
        let trash = userHome.appendingPathComponent(".Trash", isDirectory: true)

        var reserved = Set<String>()
        let destinations = plan.allowed.map { uniqueTrashDestination(for: $0, in: trash, reserved: &reserved, fileManager: fm) }

        let shell = adminShellScript(
            sources: plan.allowed,
            destinations: destinations,
            trashDirectory: trash,
            uid: getuid(),
            gid: getgid()
        )
        let script = adminAppleScript(shellScript: shell)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-"]
        let input = Pipe()
        let output = Pipe()
        let errorPipe = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errorPipe

        do {
            try process.run()
        } catch {
            for url in plan.allowed {
                report.failures.append(TrashFailure(url: url, reason: "No se pudo abrir la solicitud de contraseña: " + error.localizedDescription, permissionDenied: true))
            }
            return report
        }
        input.fileHandleForWriting.write(Data(script.utf8))
        try? input.fileHandleForWriting.close()
        let outData = output.fileHandleForReading.readDataToEndOfFile()
        let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""

        if process.terminationStatus != 0 {
            let cancelled = stderr.contains("-128") || stderr.localizedCaseInsensitiveContains("cancel")
            let reason = cancelled ? adminCancelledMessage : ("No se pudo completar con permisos de administrador. " + stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            for url in plan.allowed {
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: true))
            }
            return report
        }

        var status: [Int: String] = [:]
        for line in stdout.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard parts.count == 2, let idx = Int(parts[1]) else { continue }
            status[idx] = String(parts[0])
        }

        for (index, url) in plan.allowed.enumerated() {
            let dest = destinations[index]
            let moved = !fm.fileExists(atPath: url.standardizedFileURL.path) && (fm.fileExists(atPath: dest.path) || FileInfo.isSymbolicLink(dest))
            if status[index] == "OK" || moved {
                report.trashed.append(url)
                report.trashedBytes += sizes[url.standardizedFileURL.path] ?? FileInfo.size(of: dest)
            } else {
                let reason: String
                switch status[index] {
                case "MISSING": reason = "Ya no existe en esa ruta."
                case "EXISTS": reason = "Ya había un elemento con ese nombre en la Papelera. Inténtalo de nuevo."
                default: reason = "No se pudo mover a la Papelera ni con permisos de administrador."
                }
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: status[index] != "MISSING"))
            }
        }
        return report
    }

    /// Combina el resultado del primer intento con el del reintento con administrador.
    static func merge(first: TrashReport, retry: TrashReport, retried: [URL]) -> TrashReport {
        let retriedPaths = Set(retried.map { $0.standardizedFileURL.path })
        var merged = TrashReport()
        merged.trashed = first.trashed + retry.trashed
        merged.trashedBytes = first.trashedBytes + retry.trashedBytes
        merged.failures = first.failures.filter { !retriedPaths.contains($0.url.standardizedFileURL.path) }
        merged.failures.append(contentsOf: retry.failures)
        return merged
    }
}
