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

    /// Construye el script POSIX que, como root, mueve cada elemento a una carpeta temporal
    /// del usuario (/tmp/LimpiaMacNeo-TrashStage-<uuid>) y le devuelve la propiedad.
    /// Después, la propia app (con el contexto del usuario) lo pasa a la Papelera con trashItem.
    /// Así root nunca escribe en ~/.Trash, que macOS protege.
    static func adminShellScript(sources: [URL], destinations: [URL], stageDirectory: URL, uid: uid_t, gid: gid_t) -> String {
        var lines: [String] = []
        let stage = posixQuote(stageDirectory.path)
        lines.append("/bin/mkdir -p \(stage) || exit 1")
        lines.append("/usr/sbin/chown \(uid):\(gid) \(stage) || true")
        lines.append("/bin/chmod 700 \(stage) || true")
        for (index, pair) in zip(sources, destinations).enumerated() {
            let src = posixQuote(pair.0.standardizedFileURL.path)
            let dst = posixQuote(pair.1.path)
            lines.append("if [ ! -e \(src) ] && [ ! -L \(src) ]; then")
            lines.append("  printf 'MISSING\t\(index)\\t\\n'")
            lines.append("elif [ -e \(dst) ] || [ -L \(dst) ]; then")
            lines.append("  printf 'EXISTS\t\(index)\\t\\n'")
            lines.append("else")
            // Quitar el bloqueo de archivos protegidos por flags, si lo hubiera.
            lines.append("  /usr/bin/chflags -R nouchg \(src) 2>/dev/null || true")
            if isSystemLaunchDaemon(pair.0) {
                lines.append("  /bin/launchctl bootout system \(src) 2>/dev/null || true")
            }
            lines.append("  if err=$(/bin/mv \(src) \(dst) 2>&1); then")
            lines.append("    /usr/sbin/chown -R -h \(uid):\(gid) \(dst) 2>/dev/null || /usr/sbin/chown -R \(uid):\(gid) \(dst) 2>/dev/null || true")
            lines.append("    /bin/chmod -R u+rwX \(dst) 2>/dev/null || true")
            lines.append("    printf 'OK\t\(index)\\t\\n'")
            lines.append("  else")
            lines.append("    clean=$(printf '%s' \"$err\" | /usr/bin/tr '\t\r\n' '   ')")
            lines.append("    printf 'FAIL\t\(index)\\t%s\\n' \"$clean\"")
            lines.append("  fi")
            lines.append("fi")
        }
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// AppleScript que ejecuta el script con privilegios de administrador (pide la contraseña una sola vez).
    /// "without altering line endings" evita que AppleScript cambie los saltos de línea de la salida.
    static func adminAppleScript(shellScript: String) -> String {
        "do shell script \"" + appleScriptEscape(shellScript) + "\" with administrator privileges without altering line endings"
    }

    struct AdminLine: Equatable {
        let status: String
        let index: Int
        let detail: String
    }

    /// Lee la salida del script elevado. Acepta saltos \n, \r (los que pone "do shell script") y \r\n.
    static func parseAdminOutput(_ output: String) -> [Int: AdminLine] {
        let normalized = output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result: [Int: AdminLine] = [:]
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(rawLine)
            var parts = line.components(separatedBy: "\t")
            if parts.count < 2 {
                // Compatibilidad con el formato antiguo separado por espacios: "OK 0".
                parts = line.split(separator: " ", maxSplits: 2).map(String.init)
            }
            guard parts.count >= 2, let index = Int(parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
            let detail = parts.count >= 3 ? parts[2...].joined(separator: " ").trimmingCharacters(in: .whitespaces) : ""
            result[index] = AdminLine(status: parts[0].trimmingCharacters(in: .whitespaces), index: index, detail: detail)
        }
        return result
    }

    struct AdminExecution {
        var stdout = ""
        var stderr = ""
        var exitCode: Int32 = 0
        var launchError: String?
    }

    /// Ejecuta el AppleScript dentro de la app con NSAppleScript, siempre en el hilo principal.
    static func runAdminScriptInProcess(_ appleScript: String) -> AdminExecution {
        var execution = AdminExecution()
        let work = {
            guard let script = NSAppleScript(source: appleScript) else {
                execution.launchError = "No se pudo preparar la solicitud de administrador."
                return
            }
            var errorInfo: NSDictionary?
            let result = script.executeAndReturnError(&errorInfo)
            if let errorInfo {
                let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? -1
                let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "Error desconocido de AppleScript."
                execution.exitCode = Int32(code == 0 ? -1 : code)
                execution.stderr = "\(message) (\(code))"
            } else {
                execution.stdout = result.stringValue ?? ""
            }
        }
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }
        return execution
    }

    /// Respaldo: ejecuta el AppleScript con /usr/bin/osascript.
    static func runAdminScriptWithOsascript(_ appleScript: String) -> AdminExecution {
        var execution = AdminExecution()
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
            execution.launchError = error.localizedDescription
            return execution
        }
        input.fileHandleForWriting.write(Data(appleScript.utf8))
        try? input.fileHandleForWriting.close()
        let outData = output.fileHandleForReading.readDataToEndOfFile()
        let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        execution.stdout = String(data: outData, encoding: .utf8) ?? ""
        execution.stderr = String(data: errData, encoding: .utf8) ?? ""
        execution.exitCode = process.terminationStatus
        return execution
    }

    static func isCancellation(_ execution: AdminExecution) -> Bool {
        execution.exitCode == -128 || execution.stderr.contains("-128")
            || execution.stderr.localizedCaseInsensitiveContains("cancel")
            || execution.stderr.localizedCaseInsensitiveContains("cancelad")
    }

    /// Mueve a la Papelera los elementos que fallaron por permisos, pidiendo la contraseña de administrador una sola vez.
    /// Paso 1 (root): mover a /tmp/LimpiaMacNeo-TrashStage-<uuid> y devolver la propiedad al usuario.
    /// Paso 2 (la app, como usuario): FileManager.trashItem, que deja el elemento en la Papelera oficial con «Poner de nuevo».
    /// Nunca borra nada.
    static func moveToTrashWithAdminPrivileges(_ urls: [URL], sizes: [String: Int64] = [:]) -> TrashReport {
        var report = TrashReport()
        let plan = planAdminTrash(urls)
        report.failures.append(contentsOf: plan.blocked)
        guard !plan.allowed.isEmpty else { return report }

        let fm = FileManager.default
        let stage = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("LimpiaMacNeo-TrashStage-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            for url in plan.allowed {
                report.failures.append(TrashFailure(url: url, reason: "No se pudo preparar la carpeta temporal: " + error.localizedDescription, permissionDenied: true))
            }
            return report
        }

        var reserved = Set<String>()
        let destinations = plan.allowed.map { uniqueTrashDestination(for: $0, in: stage, reserved: &reserved, fileManager: fm) }

        let shell = adminShellScript(
            sources: plan.allowed,
            destinations: destinations,
            stageDirectory: stage,
            uid: getuid(),
            gid: getgid()
        )
        let script = adminAppleScript(shellScript: shell)

        // Primero dentro de la app (diálogo del sistema asociado a la app). Si AppleScript no puede
        // ejecutarse, se usa osascript como respaldo. Si el usuario cancela, no se vuelve a pedir.
        var execution = runAdminScriptInProcess(script)
        if execution.launchError != nil {
            let fallback = runAdminScriptWithOsascript(script)
            if fallback.launchError == nil { execution = fallback }
        }

        if let launchError = execution.launchError {
            for url in plan.allowed {
                report.failures.append(TrashFailure(url: url, reason: "No se pudo abrir la solicitud de contraseña: " + launchError, permissionDenied: true))
            }
            return report
        }

        if execution.exitCode != 0 {
            let detail = execution.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = isCancellation(execution)
                ? adminCancelledMessage
                : "No se pudo completar con permisos de administrador. " + (detail.isEmpty ? "Código \(execution.exitCode)." : detail)
            for url in plan.allowed {
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: true))
            }
            return report
        }

        let lines = parseAdminOutput(execution.stdout)

        for (index, url) in plan.allowed.enumerated() {
            let staged = destinations[index]
            let line = lines[index]
            let stagedExists = fm.fileExists(atPath: staged.path) || FileInfo.isSymbolicLink(staged)
            let sourceExists = fm.fileExists(atPath: url.standardizedFileURL.path) || FileInfo.isSymbolicLink(url)

            guard stagedExists && !sourceExists else {
                let reason: String
                switch line?.status {
                case "MISSING":
                    reason = "Ya no existe en esa ruta."
                case "EXISTS":
                    reason = "Ya había un elemento con ese nombre en la carpeta temporal. Inténtalo de nuevo."
                case "FAIL":
                    let detail = line?.detail ?? ""
                    reason = "macOS no permitió moverlo ni con permisos de administrador." + (detail.isEmpty ? "" : " Detalle: " + detail)
                default:
                    let extra = execution.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    reason = "No se recibió confirmación de que se moviera." + (extra.isEmpty ? "" : " Detalle: " + extra)
                }
                report.failures.append(TrashFailure(url: url, reason: reason, permissionDenied: line?.status != "MISSING"))
                continue
            }

            // El elemento ya es del usuario: pasarlo a la Papelera oficial desde la app.
            do {
                var resulting: NSURL?
                try fm.trashItem(at: staged, resultingItemURL: &resulting)
                report.trashed.append(url)
                report.trashedBytes += sizes[url.standardizedFileURL.path] ?? 0
            } catch {
                let ns = error as NSError
                report.failures.append(TrashFailure(
                    url: url,
                    reason: "Se sacó de su lugar, pero no se pudo pasar a la Papelera: \(ns.localizedDescription) Quedó guardado en \(staged.path).",
                    permissionDenied: false
                ))
            }
        }

        // Si la carpeta temporal quedó vacía, se quita; si quedó algo, se conserva para no perder nada.
        if let left = try? fm.contentsOfDirectory(atPath: stage.path), left.isEmpty {
            _ = rmdir(stage.path)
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
