import Foundation
import AppKit

// MARK: - Modelos del release

struct GitHubAsset: Decodable, Equatable {
    let name: String
    let browserDownloadURL: String
    let size: Int64?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

struct GitHubRelease: Decodable, Equatable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String?
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }

    /// Versión sin la "v" inicial.
    var version: String { UpdateService.normalizeVersion(tagName) }
}

enum UpdateCheckResult {
    case upToDate(current: String)
    case available(release: GitHubRelease, asset: GitHubAsset?)
    case failed(message: String)
}

// MARK: - Servicio

enum UpdateService {
    static let repo = "ebg-group457/limpiamac-neo"
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/ebg-group457/limpiamac-neo/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/ebg-group457/limpiamac-neo/releases")!
    static let preferredAssetName = "LimpiaMacNeo-arm64.zip"
    static let fallbackVersion = "1.1.0"

    /// Versión instalada según el Info.plist del bundle.
    static var installedVersion: String {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.trimmingCharacters(in: .whitespaces).isEmpty {
            return normalizeVersion(v)
        }
        return fallbackVersion
    }

    static func normalizeVersion(_ raw: String) -> String {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.hasPrefix("v") || v.hasPrefix("V") { v.removeFirst() }
        return v
    }

    /// Componentes numéricos: "1.2" -> [1, 2]; "1.2.0-beta" -> [1, 2, 0].
    static func versionComponents(_ raw: String) -> [Int] {
        let v = normalizeVersion(raw)
        return v.split(separator: ".").map { part in
            let digits = part.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = versionComponents(candidate)
        let b = versionComponents(current)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func parseRelease(_ data: Data) throws -> GitHubRelease {
        try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    /// Primero LimpiaMacNeo-arm64.zip (sin distinguir mayúsculas); si no, el primer .zip.
    static func selectAsset(from assets: [GitHubAsset]) -> GitHubAsset? {
        if let preferred = assets.first(where: { $0.name.lowercased() == preferredAssetName.lowercased() }) {
            return preferred
        }
        return assets.first { $0.name.lowercased().hasSuffix(".zip") }
    }

    static func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("LimpiaMacNeo", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    /// Consulta el último release y lo compara con la versión instalada.
    static func check(current: String = installedVersion, completion: @escaping (UpdateCheckResult) -> Void) {
        let task = URLSession.shared.dataTask(with: makeRequest(latestReleaseURL)) { data, response, error in
            if let error {
                let ns = error as NSError
                let message: String
                if ns.domain == NSURLErrorDomain && (ns.code == NSURLErrorNotConnectedToInternet || ns.code == NSURLErrorNetworkConnectionLost || ns.code == NSURLErrorTimedOut || ns.code == NSURLErrorCannotFindHost) {
                    message = "No hay conexión a internet. Revisa tu red e inténtalo de nuevo."
                } else {
                    message = "No se pudo buscar actualizaciones: " + error.localizedDescription
                }
                completion(.failed(message: message))
                return
            }
            guard let http = response as? HTTPURLResponse, let data else {
                completion(.failed(message: "GitHub no respondió. Inténtalo más tarde."))
                return
            }
            if http.statusCode == 404 {
                completion(.failed(message: "Todavía no hay versiones publicadas en GitHub."))
                return
            }
            if http.statusCode == 403 || http.statusCode == 429 {
                completion(.failed(message: "GitHub limitó las consultas por ahora. Inténtalo más tarde."))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                completion(.failed(message: "GitHub respondió con el código \(http.statusCode)."))
                return
            }
            do {
                let release = try parseRelease(data)
                if isVersion(release.tagName, newerThan: current) {
                    completion(.available(release: release, asset: selectAsset(from: release.assets)))
                } else {
                    completion(.upToDate(current: current))
                }
            } catch {
                completion(.failed(message: "No se pudo leer la información de la versión publicada."))
            }
        }
        task.resume()
    }
}

// MARK: - Descarga con progreso

final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var destination: URL?
    private var completion: ((Result<URL, Error>) -> Void)?
    private let onProgress: (Double) -> Void

    init(onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
    }

    func download(from url: URL, to destination: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        self.destination = destination
        self.completion = completion
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: UpdateService.makeRequest(url)).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let p = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.onProgress(min(1, max(0, p))) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let destination else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            finish(.failure(UpdateInstallError.message("La descarga falló (código \(http.statusCode)).")))
            return
        }
        do {
            // Mover el temporal de URLSession al destino. Si ya existe, usar otro nombre no aplica: la carpeta es nueva.
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
        session.finishTasksAndInvalidate()
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let completion else { return }
        self.completion = nil
        DispatchQueue.main.async { completion(result) }
    }
}

enum UpdateInstallError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

// MARK: - Instalación de la actualización

enum UpdateInstaller {

    struct Prepared {
        let workDirectory: URL
        let zipURL: URL
        let extractedDirectory: URL
    }

    static func prepareWorkDirectory() throws -> Prepared {
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("LimpiaMacNeo-Update-\(UUID().uuidString)", isDirectory: true)
        let extracted = dir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        return Prepared(workDirectory: dir, zipURL: dir.appendingPathComponent("release.zip"), extractedDirectory: extracted)
    }

    @discardableResult
    static func run(_ executable: String, _ arguments: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// Descomprime y busca "LimpiaMac Neo.app" en la raíz extraída o en el primer nivel.
    static func extract(zip: URL, to extracted: URL) throws -> URL {
        let status = try run("/usr/bin/ditto", ["-xk", zip.path, extracted.path])
        guard status == 0 else {
            throw UpdateInstallError.message("No se pudo descomprimir la actualización.")
        }
        guard let app = findApp(in: extracted) else {
            throw UpdateInstallError.message("El archivo descargado no contiene «LimpiaMac Neo.app».")
        }
        return app
    }

    static func findApp(in extracted: URL) -> URL? {
        let fm = FileManager.default
        let direct = extracted.appendingPathComponent("LimpiaMac Neo.app", isDirectory: true)
        if fm.fileExists(atPath: direct.path) { return direct }
        let children = (try? fm.contentsOfDirectory(at: extracted, includingPropertiesForKeys: nil)) ?? []
        for child in children.sorted(by: { $0.path < $1.path }) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let nested = child.appendingPathComponent("LimpiaMac Neo.app", isDirectory: true)
            if fm.fileExists(atPath: nested.path) { return nested }
        }
        // Último recurso: cualquier .app en la raíz.
        if let any = children.first(where: { $0.pathExtension == "app" }) { return any }
        return nil
    }

    static func destinationURL() -> URL {
        let bundle = Bundle.main.bundleURL
        if bundle.pathExtension == "app" { return bundle }
        return URL(fileURLWithPath: "/Applications/LimpiaMac Neo.app", isDirectory: true)
    }

    static func destinationNeedsAdmin(_ destination: URL) -> Bool {
        let parent = destination.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.isWritableFile(atPath: parent.path) { return true }
        if fm.fileExists(atPath: destination.path) && !fm.isWritableFile(atPath: destination.path) { return true }
        return false
    }

    /// Script que espera a que salga la app, respalda la anterior, pone la nueva, quita la cuarentena y la abre.
    static func replaceScript(pid: Int32, destination: URL, newApp: URL, backup: URL, openAsUser: uid_t? = nil) -> String {
        let dest = TrashService.posixQuote(destination.path)
        let new = TrashService.posixQuote(newApp.path)
        let back = TrashService.posixQuote(backup.path)
        var lines: [String] = ["#!/bin/sh"]
            lines.append("i=0")
            lines.append("while /bin/kill -0 \(pid) 2>/dev/null && [ $i -lt 60 ]; do")
            lines.append("  /bin/sleep 0.2")
            lines.append("  i=$((i + 1))")
            lines.append("done")
        lines.append("/bin/sleep 1")
        lines.append("if [ -e \(dest) ]; then")
        lines.append("  /bin/mv \(dest) \(back) || exit 1")
        lines.append("fi")
        lines.append("if /bin/mv \(new) \(dest); then")
        lines.append("  /usr/bin/xattr -dr com.apple.quarantine \(dest) 2>/dev/null || true")
        if let uid = openAsUser {
            // El script corre como root: abrir la app como el usuario, no como root.
            lines.append("  /bin/launchctl asuser \(uid) /usr/bin/open \(dest)")
        } else {
            lines.append("  /usr/bin/open \(dest)")
        }
        lines.append("else")
        lines.append("  if [ -e \(back) ] && [ ! -e \(dest) ]; then")
        lines.append("    /bin/mv \(back) \(dest) || true")
        lines.append("  fi")
        lines.append("  exit 1")
        lines.append("fi")
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// Lanza el reemplazo sin permisos de administrador, desacoplado de la app.
    static func launchDetachedReplace(script: String, in workDirectory: URL) throws {
        let scriptURL = workDirectory.appendingPathComponent("reemplazar.sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        p.arguments = ["/bin/sh", scriptURL.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        try p.run()
    }

    enum AdminResult {
        case success
        case cancelled
        case failed(String)
    }

    /// Ejecuta el reemplazo con permisos de administrador (pide la contraseña una sola vez).
    /// Pide la contraseña y lanza el script de reemplazo desacoplado (como root). Vuelve apenas queda lanzado.
    static func launchDetachedReplaceWithAdmin(script: String, in workDirectory: URL) -> AdminResult {
        let scriptURL = workDirectory.appendingPathComponent("reemplazar-admin.sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        } catch {
            return .failed("No se pudo preparar la instalación: " + error.localizedDescription)
        }
        let launcher = "/usr/bin/nohup /bin/sh " + TrashService.posixQuote(scriptURL.path) + " >/dev/null 2>&1 &\nexit 0"
        return replaceWithAdmin(script: launcher)
    }

    static func replaceWithAdmin(script: String) -> AdminResult {
        let appleScript = TrashService.adminAppleScript(shellScript: script)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-"]
        let input = Pipe()
        let err = Pipe()
        p.standardInput = input
        p.standardOutput = Pipe()
        p.standardError = err
        do {
            try p.run()
        } catch {
            return .failed("No se pudo pedir la contraseña de administrador: " + error.localizedDescription)
        }
        input.fileHandleForWriting.write(Data(appleScript.utf8))
        try? input.fileHandleForWriting.close()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus == 0 { return .success }
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        if stderr.contains("-128") || stderr.localizedCaseInsensitiveContains("cancel") {
            return .cancelled
        }
        return .failed("No se pudo instalar la actualización con permisos de administrador. " + stderr.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

// MARK: - Estado observable

final class UpdateController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case checking
        case downloading
        case installing
        case readyToRestart
        case failed
    }

    @Published var phase: Phase = .idle
    @Published var availableRelease: GitHubRelease?
    @Published var availableAsset: GitHubAsset?
    @Published var showSheet = false
    /// Mensaje de la comprobación manual, mostrado en la barra lateral.
    @Published var statusMessage = ""
    /// Mensaje dentro de la hoja.
    @Published var sheetMessage = ""
    @Published var progress: Double = 0

    let installedVersion = UpdateService.installedVersion
    private var downloader: UpdateDownloader?
    private var didAutoCheck = false

    var installedLabel: String { "v" + installedVersion }

    var availableLabel: String? {
        guard let release = availableRelease else { return nil }
        return "Nueva v" + release.version + " disponible"
    }

    var isBusy: Bool {
        phase == .checking || phase == .downloading || phase == .installing || phase == .readyToRestart
    }

    /// Comprobación discreta al abrir la app.
    func autoCheck() {
        guard !didAutoCheck else { return }
        didAutoCheck = true
        UpdateService.check { result in
            DispatchQueue.main.async {
                if case .available(let release, let asset) = result {
                    self.availableRelease = release
                    self.availableAsset = asset
                }
            }
        }
    }

    /// Comprobación manual con mensajes claros.
    func manualCheck() {
        guard !isBusy else { return }
        phase = .checking
        statusMessage = "Buscando actualizaciones…"
        UpdateService.check { result in
            DispatchQueue.main.async {
                self.phase = .idle
                switch result {
                case .upToDate(let current):
                    self.availableRelease = nil
                    self.availableAsset = nil
                    self.statusMessage = "Ya tienes la última versión (v\(current))"
                case .available(let release, let asset):
                    self.availableRelease = release
                    self.availableAsset = asset
                    self.statusMessage = "Hay una versión nueva: v\(release.version)"
                    self.sheetMessage = ""
                    self.showSheet = true
                case .failed(let message):
                    self.statusMessage = message
                }
            }
        }
    }

    func openSheet() {
        sheetMessage = ""
        showSheet = true
    }

    func openReleasePage() {
        if let s = availableRelease?.htmlURL, let url = URL(string: s) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(UpdateService.releasesPageURL)
        }
    }

    func installUpdate() {
        guard let asset = availableAsset, let url = URL(string: asset.browserDownloadURL) else {
            phase = .failed
            sheetMessage = "Esta versión no trae un archivo .zip para descargar. Puedes descargarla desde GitHub."
            return
        }
        phase = .downloading
        progress = 0
        sheetMessage = "Descargando la actualización…"

        let prepared: UpdateInstaller.Prepared
        do {
            prepared = try UpdateInstaller.prepareWorkDirectory()
        } catch {
            phase = .failed
            sheetMessage = "No se pudo preparar la carpeta temporal: " + error.localizedDescription
            return
        }

        let downloader = UpdateDownloader { [weak self] p in
            self?.progress = p
        }
        self.downloader = downloader
        downloader.download(from: url, to: prepared.zipURL) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.phase = .failed
                self.sheetMessage = "No se pudo descargar la actualización: " + error.localizedDescription
            case .success(let zip):
                self.phase = .installing
                self.sheetMessage = "Preparando la instalación…"
                DispatchQueue.global(qos: .userInitiated).async {
                    self.install(zip: zip, prepared: prepared)
                }
            }
        }
    }

    private func install(zip: URL, prepared: UpdateInstaller.Prepared) {
        do {
            let newApp = try UpdateInstaller.extract(zip: zip, to: prepared.extractedDirectory)
            let destination = UpdateInstaller.destinationURL()
            let backup = prepared.workDirectory.appendingPathComponent("previous.app", isDirectory: true)
            let pid = ProcessInfo.processInfo.processIdentifier

            if UpdateInstaller.destinationNeedsAdmin(destination) {
                DispatchQueue.main.async {
                    self.sheetMessage = "macOS pedirá la contraseña de administrador para reemplazar la app en \(destination.deletingLastPathComponent().path)."
                }
                // El script reemplaza mientras la app sigue abierta y la vuelve a abrir unos segundos después.
                let script = UpdateInstaller.replaceScript(pid: pid, destination: destination, newApp: newApp, backup: backup, openAsUser: getuid())
                let result = UpdateInstaller.launchDetachedReplaceWithAdmin(script: script, in: prepared.workDirectory)
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        self.phase = .readyToRestart
                        self.sheetMessage = "Actualización instalada. La app se reiniciará."
                        NSApplication.shared.terminate(nil)
                    case .cancelled:
                        self.phase = .failed
                        self.sheetMessage = "Cancelaste la solicitud de contraseña de administrador."
                    case .failed(let message):
                        self.phase = .failed
                        self.sheetMessage = message
                    }
                }
            } else {
                let script = UpdateInstaller.replaceScript(pid: pid, destination: destination, newApp: newApp, backup: backup)
                try UpdateInstaller.launchDetachedReplace(script: script, in: prepared.workDirectory)
                DispatchQueue.main.async {
                    self.phase = .readyToRestart
                    self.sheetMessage = "Actualización lista. La app se reiniciará."
                    NSApplication.shared.terminate(nil)
                }
            }
        } catch {
            DispatchQueue.main.async {
                self.phase = .failed
                self.sheetMessage = error.localizedDescription
            }
        }
    }
}
