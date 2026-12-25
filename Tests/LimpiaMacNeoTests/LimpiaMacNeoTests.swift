import XCTest
@testable import LimpiaMacNeo

final class LimpiaMacNeoTests: XCTestCase {

    // MARK: Identificadores de Apple

    func testAppleIdentifiersAreDetected() {
        XCTAssertTrue(SafetyRules.isAppleIdentifier("com.apple.Safari"))
        XCTAssertTrue(SafetyRules.isAppleIdentifier("group.com.apple.notes"))
        XCTAssertTrue(SafetyRules.isAppleIdentifier("apple.cim"))
        XCTAssertTrue(SafetyRules.isAppleIdentifier("ABCDE12345.com.apple.something"))
        XCTAssertFalse(SafetyRules.isAppleIdentifier("com.spotify.client"))
        XCTAssertFalse(SafetyRules.isAppleIdentifier("com.applefan.app"))
    }

    func testProtectedNames() {
        XCTAssertTrue(SafetyRules.isProtectedName("CloudDocs"))
        XCTAssertTrue(SafetyRules.isProtectedName("Keychains"))
        XCTAssertTrue(SafetyRules.isProtectedName("com.apple.finder.plist"))
        XCTAssertTrue(SafetyRules.isProtectedName(".hidden"))
        XCTAssertFalse(SafetyRules.isProtectedName("com.spotify.client"))
    }

    // MARK: Coincidencias del desinstalador

    func testRelatedMatchByBundleIdentifier() {
        let bid = "com.example.miapp"
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "com.example.miapp.plist", bundleIdentifier: bid, names: [], isGroupContainer: false), .bundleIdentifier)
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "com.example.miapp.savedState", bundleIdentifier: bid, names: [], isGroupContainer: false), .bundleIdentifier)
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "com.example.miapp.helper", bundleIdentifier: bid, names: [], isGroupContainer: false), .bundleIdentifier)
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "ABCDE12345.com.example.miapp", bundleIdentifier: bid, names: [], isGroupContainer: true), .groupContainer)
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "group.com.example.miapp", bundleIdentifier: bid, names: [], isGroupContainer: true), .groupContainer)
        XCTAssertNil(RelatedFilesScanner.matchKind(entryName: "com.example.miapp2", bundleIdentifier: bid, names: [], isGroupContainer: false))
        XCTAssertNil(RelatedFilesScanner.matchKind(entryName: "com.other.app", bundleIdentifier: bid, names: [], isGroupContainer: false))
    }

    func testRelatedMatchByName() {
        XCTAssertEqual(RelatedFilesScanner.matchKind(entryName: "Mi App", bundleIdentifier: "com.example.x", names: ["mi app"], isGroupContainer: false), .appName)
        XCTAssertFalse(SafetyRules.isDistinctiveAppName("App"))
        XCTAssertFalse(SafetyRules.isDistinctiveAppName("Google"))
        XCTAssertTrue(SafetyRules.isDistinctiveAppName("Spotify"))
    }

    // MARK: Huérfanos

    func testOrphanIdentifierExtraction() {
        XCTAssertEqual(OrphanScanner.bundleIdentifier(from: "com.example.vieja"), "com.example.vieja")
        XCTAssertEqual(OrphanScanner.bundleIdentifier(from: "ABCDE12345.com.example.vieja"), "com.example.vieja")
        XCTAssertEqual(OrphanScanner.bundleIdentifier(from: "group.com.example.vieja"), "com.example.vieja")
        XCTAssertNil(OrphanScanner.bundleIdentifier(from: "Mi Carpeta"))
    }

    func testByHostUUIDStripping() {
        XCTAssertEqual(
            OrphanScanner.stripByHostUUID("com.example.vieja.0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9"),
            "com.example.vieja"
        )
        XCTAssertNil(OrphanScanner.stripByHostUUID("com.example.vieja"))
    }

    // MARK: Duplicados

    private func makeGroup() -> DuplicateGroup {
        let old = DuplicateFile(url: URL(fileURLWithPath: "/tmp/a.txt"), size: 10, modified: Date(timeIntervalSince1970: 100), created: Date(timeIntervalSince1970: 100))
        let mid = DuplicateFile(url: URL(fileURLWithPath: "/tmp/b.txt"), size: 10, modified: Date(timeIntervalSince1970: 200), created: Date(timeIntervalSince1970: 200))
        let new = DuplicateFile(url: URL(fileURLWithPath: "/tmp/c.txt"), size: 10, modified: Date(timeIntervalSince1970: 300), created: Date(timeIntervalSince1970: 300))
        return DuplicateGroup(hash: "abc", size: 10, files: [old, mid, new])
    }

    func testKeepOldestAndNewestAlwaysKeepOne() {
        let oldest = DuplicateScanner.apply(.oldest, to: makeGroup())
        XCTAssertFalse(oldest.files[0].isSelected)
        XCTAssertEqual(oldest.selectedCount, 2)

        let newest = DuplicateScanner.apply(.newest, to: makeGroup())
        XCTAssertFalse(newest.files[2].isSelected)
        XCTAssertEqual(newest.selectedCount, 2)

        let cleared = DuplicateScanner.clearSelection(oldest)
        XCTAssertEqual(cleared.selectedCount, 0)
    }

    func testCannotSelectLastCopy() {
        var g = DuplicateScanner.apply(.oldest, to: makeGroup())
        // Solo queda sin marcar la copia más antigua: no se puede marcar.
        XCTAssertFalse(DuplicateScanner.canSelect(fileID: g.files[0].id, in: g))
        XCTAssertTrue(DuplicateScanner.canSelect(fileID: g.files[1].id, in: g))

        for i in g.files.indices { g.files[i].isSelected = true }
        let fixed = DuplicateScanner.enforceKeepOne([g])
        XCTAssertEqual(fixed[0].selectedCount, 2)
    }

    func testSHA256Streaming() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("limpiamac-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.bin")
        let b = dir.appendingPathComponent("b.bin")
        let data = Data(repeating: 7, count: 200_000)
        try data.write(to: a)
        try data.write(to: b)
        let ha = DuplicateScanner.sha256(of: a)
        let hb = DuplicateScanner.sha256(of: b)
        XCTAssertNotNil(ha)
        XCTAssertEqual(ha, hb)
        XCTAssertEqual(ha?.count, 64)
    }

    // MARK: Seguridad de la Papelera

    func testForbiddenPathsAreBlocked() {
        XCTAssertNotNil(SafetyRules.trashBlockReason(for: URL(fileURLWithPath: "/")))
        XCTAssertNotNil(SafetyRules.trashBlockReason(for: URL(fileURLWithPath: "/System/Applications/Mail.app")))
        XCTAssertNotNil(SafetyRules.trashBlockReason(for: SafetyRules.home))
        XCTAssertNotNil(SafetyRules.trashBlockReason(for: SafetyRules.userLibrary))
        XCTAssertNotNil(SafetyRules.trashBlockReason(for: SafetyRules.userLibrary.appendingPathComponent("Preferences/com.apple.finder.plist")))
        XCTAssertNil(SafetyRules.trashBlockReason(for: SafetyRules.home.appendingPathComponent("Downloads/archivo-duplicado.txt")))
    }

    // MARK: - Permisos de administrador

    func testPOSIXQuote() {
        XCTAssertEqual(TrashService.posixQuote("/Library/LaunchDaemons/a.plist"), "'/Library/LaunchDaemons/a.plist'")
        XCTAssertEqual(TrashService.posixQuote("/Library/App Support/Mi App"), "'/Library/App Support/Mi App'")
        XCTAssertEqual(TrashService.posixQuote("/tmp/Angel's file"), "'/tmp/Angel'\\''s file'")
        XCTAssertEqual(TrashService.posixQuote("/tmp/$(whoami) `id` \"x\""), "'/tmp/$(whoami) `id` \"x\"'")
    }

    func testAppleScriptEscape() {
        XCTAssertEqual(TrashService.appleScriptEscape("a\\b"), "a\\\\b")
        XCTAssertEqual(TrashService.appleScriptEscape("di \"hola\""), "di \\\"hola\\\"")
        XCTAssertEqual(TrashService.appleScriptEscape("linea1\nlinea2"), "linea1\\nlinea2")
        let script = TrashService.adminAppleScript(shellScript: "echo 'a'\necho \"b\"")
        XCTAssertTrue(script.hasPrefix("do shell script \""))
        XCTAssertTrue(script.hasSuffix("\" with administrator privileges without altering line endings"))
        XCTAssertTrue(script.contains("\\n"))
        XCTAssertFalse(script.contains("\n"))
    }

    func testLaunchDaemonDetection() {
        XCTAssertTrue(TrashService.isSystemLaunchDaemon(URL(fileURLWithPath: "/Library/LaunchDaemons/com.macpaw.CleanMyMac5.Agent.plist")))
        XCTAssertFalse(TrashService.isSystemLaunchDaemon(URL(fileURLWithPath: "/Library/LaunchAgents/com.example.agent.plist")))
        XCTAssertFalse(TrashService.isSystemLaunchDaemon(URL(fileURLWithPath: "/Library/LaunchDaemons/carpeta/x.plist")))
        XCTAssertFalse(TrashService.isSystemLaunchDaemon(URL(fileURLWithPath: "/Library/LaunchDaemons/readme.txt")))
    }

    func testAdminPlanBlocksProtectedPaths() {
        let plan = TrashService.planAdminTrash([
            URL(fileURLWithPath: "/System/Library/LaunchDaemons/com.apple.x.plist"),
            URL(fileURLWithPath: "/Library"),
            SafetyRules.userLibrary.appendingPathComponent("Preferences/com.apple.finder.plist"),
            URL(fileURLWithPath: "/Library/LaunchDaemons/no-existe-\(UUID().uuidString).plist")
        ])
        XCTAssertTrue(plan.allowed.isEmpty)
        XCTAssertEqual(plan.blocked.count, 4)
        XCTAssertTrue(plan.blocked.allSatisfy { !$0.permissionDenied })
    }

    func testAdminShellScriptStagesOutsideTrashAndUnloadsDaemon() {
        let src = URL(fileURLWithPath: "/Library/LaunchDaemons/com.macpaw.CleanMyMac5.Agent.plist")
        let stage = URL(fileURLWithPath: "/tmp/LimpiaMacNeo-TrashStage-test")
        let dst = stage.appendingPathComponent("com.macpaw.CleanMyMac5.Agent.plist")
        let script = TrashService.adminShellScript(sources: [src], destinations: [dst], stageDirectory: stage, uid: 501, gid: 20)
        XCTAssertTrue(script.contains("/bin/launchctl bootout system '/Library/LaunchDaemons/com.macpaw.CleanMyMac5.Agent.plist'"))
        XCTAssertTrue(script.contains("/bin/mv '/Library/LaunchDaemons/com.macpaw.CleanMyMac5.Agent.plist' '/tmp/LimpiaMacNeo-TrashStage-test/com.macpaw.CleanMyMac5.Agent.plist'"))
        XCTAssertTrue(script.contains("chown -R -h 501:20 '/tmp/LimpiaMacNeo-TrashStage-test/com.macpaw.CleanMyMac5.Agent.plist'"))
        XCTAssertTrue(script.contains("chflags -R nouchg"))
        XCTAssertFalse(script.contains(".Trash"))
        XCTAssertFalse(script.contains("$HOME"))
        XCTAssertFalse(script.contains("set -e"))
    }

    func testParseAdminOutputWithCarriageReturns() {
        // "do shell script" convierte los saltos de línea en retornos de carro.
        let cr = "OK\t0\t\rFAIL\t1\tmv: rename failed\rMISSING\t2\t\r"
        let parsedCR = TrashService.parseAdminOutput(cr)
        XCTAssertEqual(parsedCR.count, 3)
        XCTAssertEqual(parsedCR[0]?.status, "OK")
        XCTAssertEqual(parsedCR[1]?.status, "FAIL")
        XCTAssertEqual(parsedCR[1]?.detail, "mv: rename failed")
        XCTAssertEqual(parsedCR[2]?.status, "MISSING")

        let lf = "OK\t0\t\nFAIL\t1\tOperation not permitted\n"
        let parsedLF = TrashService.parseAdminOutput(lf)
        XCTAssertEqual(parsedLF[0]?.status, "OK")
        XCTAssertEqual(parsedLF[1]?.detail, "Operation not permitted")

        let crlf = "EXISTS\t0\t\r\nOK\t1\t\r\n"
        let parsedCRLF = TrashService.parseAdminOutput(crlf)
        XCTAssertEqual(parsedCRLF[0]?.status, "EXISTS")
        XCTAssertEqual(parsedCRLF[1]?.status, "OK")

        let old = "OK 0\rFAIL 1\r"
        let parsedOld = TrashService.parseAdminOutput(old)
        XCTAssertEqual(parsedOld[0]?.status, "OK")
        XCTAssertEqual(parsedOld[1]?.status, "FAIL")
    }

    func testUniqueTrashDestinationAddsSuffix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("limpiamac-trash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("agente.plist"))
        var reserved = Set<String>()
        let first = TrashService.uniqueTrashDestination(for: URL(fileURLWithPath: "/Library/LaunchDaemons/agente.plist"), in: dir, reserved: &reserved)
        XCTAssertEqual(first.lastPathComponent, "agente 1.plist")
        let second = TrashService.uniqueTrashDestination(for: URL(fileURLWithPath: "/Library/LaunchDaemons/agente.plist"), in: dir, reserved: &reserved)
        XCTAssertEqual(second.lastPathComponent, "agente 2.plist")
        let other = TrashService.uniqueTrashDestination(for: URL(fileURLWithPath: "/Library/otro"), in: dir, reserved: &reserved)
        XCTAssertEqual(other.lastPathComponent, "otro")
    }

    func testMergeKeepsFirstSuccessesAndRetryResults() {
        let a = URL(fileURLWithPath: "/Applications/A.app")
        let b = URL(fileURLWithPath: "/Library/LaunchDaemons/b.plist")
        var first = TrashReport()
        first.trashed = [a]
        first.trashedBytes = 10
        first.failures = [TrashFailure(url: b, reason: "permiso", permissionDenied: true)]
        var retry = TrashReport()
        retry.trashed = [b]
        retry.trashedBytes = 5
        let merged = TrashService.merge(first: first, retry: retry, retried: [b])
        XCTAssertEqual(merged.trashed.count, 2)
        XCTAssertEqual(merged.trashedBytes, 15)
        XCTAssertTrue(merged.failures.isEmpty)
    }

    // MARK: - Actualizaciones

    func testSemanticVersionComparison() {
        XCTAssertTrue(UpdateService.isVersion("1.2.0", newerThan: "1.1.0"))
        XCTAssertTrue(UpdateService.isVersion("v1.2.0", newerThan: "1.1.0"))
        XCTAssertTrue(UpdateService.isVersion("V1.10.0", newerThan: "1.2"))
        XCTAssertTrue(UpdateService.isVersion("1.2", newerThan: "1.1.9"))
        XCTAssertTrue(UpdateService.isVersion("2.0", newerThan: "1.9.9"))
        XCTAssertFalse(UpdateService.isVersion("1.1.0", newerThan: "1.1.0"))
        XCTAssertFalse(UpdateService.isVersion("v1.1", newerThan: "1.1.0"))
        XCTAssertFalse(UpdateService.isVersion("1.0.9", newerThan: "1.1.0"))
        XCTAssertEqual(UpdateService.normalizeVersion(" v1.3.0 "), "1.3.0")
    }

    private let releaseJSON = """
    {
      "tag_name": "v1.2.0",
      "name": "LimpiaMac Neo v1.2.0",
      "body": "Mejoras de limpieza",
      "html_url": "https://github.com/ebg-group457/limpiamac-neo/releases/tag/v1.2.0",
      "draft": false,
      "prerelease": false,
      "assets": [
        {"name": "notas.txt", "browser_download_url": "https://example.com/notas.txt", "size": 10},
        {"name": "Otro.zip", "browser_download_url": "https://example.com/Otro.zip", "size": 20},
        {"name": "limpiamacneo-ARM64.zip", "browser_download_url": "https://example.com/limpiamacneo-ARM64.zip", "size": 30}
      ]
    }
    """

    func testParseGitHubRelease() throws {
        let release = try UpdateService.parseRelease(Data(releaseJSON.utf8))
        XCTAssertEqual(release.tagName, "v1.2.0")
        XCTAssertEqual(release.version, "1.2.0")
        XCTAssertEqual(release.body, "Mejoras de limpieza")
        XCTAssertEqual(release.assets.count, 3)
        XCTAssertTrue(UpdateService.isVersion(release.tagName, newerThan: "1.1.0"))
    }

    func testAssetSelection() throws {
        let release = try UpdateService.parseRelease(Data(releaseJSON.utf8))
        let chosen = UpdateService.selectAsset(from: release.assets)
        XCTAssertEqual(chosen?.name, "limpiamacneo-ARM64.zip")

        let fallback = [
            GitHubAsset(name: "readme.txt", browserDownloadURL: "https://example.com/readme.txt", size: nil),
            GitHubAsset(name: "LimpiaMac-universal.zip", browserDownloadURL: "https://example.com/u.zip", size: nil)
        ]
        XCTAssertEqual(UpdateService.selectAsset(from: fallback)?.name, "LimpiaMac-universal.zip")

        let none = [GitHubAsset(name: "readme.txt", browserDownloadURL: "https://example.com/readme.txt", size: nil)]
        XCTAssertNil(UpdateService.selectAsset(from: none))
    }

    func testReplaceScriptMovesWithoutDeleting() {
        let dest = URL(fileURLWithPath: "/Applications/LimpiaMac Neo.app")
        let newApp = URL(fileURLWithPath: "/tmp/LimpiaMacNeo-Update-x/extracted/LimpiaMac Neo.app")
        let backup = URL(fileURLWithPath: "/tmp/LimpiaMacNeo-Update-x/previous.app")
        let script = UpdateInstaller.replaceScript(pid: 123, destination: dest, newApp: newApp, backup: backup)
        XCTAssertTrue(script.contains("/bin/mv '/Applications/LimpiaMac Neo.app' '/tmp/LimpiaMacNeo-Update-x/previous.app'"))
        XCTAssertTrue(script.contains("/bin/mv '/tmp/LimpiaMacNeo-Update-x/extracted/LimpiaMac Neo.app' '/Applications/LimpiaMac Neo.app'"))
        XCTAssertTrue(script.contains("/usr/bin/xattr -dr com.apple.quarantine '/Applications/LimpiaMac Neo.app'"))
        XCTAssertTrue(script.contains("/usr/bin/open '/Applications/LimpiaMac Neo.app'"))
        XCTAssertTrue(script.contains("/bin/kill -0 123"))
    }
}
