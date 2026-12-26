import CraCore
import Foundation
import SQLite3

/// Minimal stand-in for `AppPaths` so the harness compiles `SafeStorage.swift`
/// and `CredentialImport.swift` directly without pulling in `SidebarStore`.
enum AppPaths {
    static let supportDir: URL = {
        let custom = ProcessInfo.processInfo.environment["CRA_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let dir = custom.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("cra-safe-storage-tests", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return DataFolderPath.resolved(dir)
    }()
    static var chromiumCache: URL { supportDir.appendingPathComponent("Chromium", isDirectory: true) }
    static func file(_ name: String) -> URL { supportDir.appendingPathComponent(name) }
}

private let mockKey = ChromiumCrypto.key(fromSecret: "mock_password")
private let testSecret = "dGVzdC1zZWNyZXQtMTIzNA=="
private let newKey = ChromiumCrypto.key(fromSecret: testSecret)

private final class DenyReadState {
    let targetAction: Int32
    let matchArg1: String?
    let matchArg2: String?
    var denied = false

    init(action: Int32, arg1: String? = nil, arg2: String? = nil) {
        self.targetAction = action
        self.matchArg1 = arg1
        self.matchArg2 = arg2
    }
}

private func denyAuthorizer(
    context: UnsafeMutableRawPointer?,
    action: Int32,
    arg1: UnsafePointer<CChar>?,
    arg2: UnsafePointer<CChar>?,
    arg3: UnsafePointer<CChar>?,
    arg4: UnsafePointer<CChar>?
) -> Int32 {
    guard let context else { return SQLITE_OK }
    let state = Unmanaged<DenyReadState>.fromOpaque(context).takeUnretainedValue()
    guard action == state.targetAction else { return SQLITE_OK }
    let s1 = arg1.map { String(cString: $0) }
    let s2 = arg2.map { String(cString: $0) }
    if let match1 = state.matchArg1, s1 != match1 { return SQLITE_OK }
    if let match2 = state.matchArg2, s2 != match2 { return SQLITE_OK }
    state.denied = true
    return SQLITE_DENY
}

@main
struct SafeStorageTests {
    private static var failures: [String] = []
    private static var passed = 0

    static func main() {
        run("markerWriteFailureStillSetsUsesKeychain", markerWriteFailureStillSetsUsesKeychain)
        run("prepareWithAndWithoutMarkerWhenProfileBusy", prepareWithAndWithoutMarkerWhenProfileBusy)
        run("prepareSkipsWhenNotEligibleOrNoSecret", prepareSkipsWhenNotEligibleOrNoSecret)
        run("prepareWithMissingRootSucceedsAndWritesMarker", prepareWithMissingRootSucceedsAndWritesMarker)
        run("migrateNormalDBAndSkipsAlreadyMigrated", migrateNormalDBAndSkipsAlreadyMigrated)
        run("migrateSkipsWithoutRowidVirtualAndViewTables", migrateSkipsWithoutRowidVirtualAndViewTables)
        run("migrateHandlesQuotedTableAndColumnNames", migrateHandlesQuotedTableAndColumnNames)
        run("migrateWithoutMetaTableSucceeds", migrateWithoutMetaTableSucceeds)
        run("migrateFailsAndRollsBackOnCorruptOrWrongMeta", migrateFailsAndRollsBackOnCorruptOrWrongMeta)
        run("migrateFailsAndRollsBackOnLockedLaterDB", migrateFailsAndRollsBackOnLockedLaterDB)
        run("migrateFailsAndRollsBackOnUnopenableLaterDB", migrateFailsAndRollsBackOnUnopenableLaterDB)
        run("migrateFailsOnUnreadableRoot", migrateFailsOnUnreadableRoot)
        run("reencryptReturnsNilOnSqliteReadErrors", reencryptReturnsNilOnSqliteReadErrors)
        run("migrateFailsAndRollsBackOnCorruptPendingCredentials", migrateFailsAndRollsBackOnCorruptPendingCredentials)

        if !failures.isEmpty {
            print("FAILED (\(failures.count) failed, \(passed) passed):")
            for f in failures { print("  - \(f)") }
            exit(1)
        }
        print("ALL PASSED (\(passed) tests)")
    }

    private static func run(_ name: String, _ body: () throws -> Void) {
        let before = failures.count
        do {
            try body()
        } catch {
            failures.append("\(name): threw \(error)")
        }
        if failures.count == before {
            passed += 1
            print("ok - \(name)")
        }
    }

    private static func expect(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            failures.append("line \(line): \(message)")
        }
    }

    private static func withTempDir(_ body: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("cra-ss-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            // Ensure any chmod 0o555 directories can be removed cleanly.
            if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                }
            }
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? fm.removeItem(at: dir)
            try? fm.removeItem(at: CredentialImport.pendingFile)
        }
        try body(dir)
    }

    private static func openDB(_ url: URL, flags: Int32 = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE) -> OpaquePointer? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return nil
        }
        return db
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private static func insertBlob(_ db: OpaquePointer, sql: String, blob: Data) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        SQLite.bind(stmt, [blob])
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    private static func readBlob(_ url: URL, sql: String) -> Data? {
        guard let db = openDB(url, flags: SQLITE_OPEN_READONLY) else { return nil }
        defer { sqlite3_close(db) }
        return SQLite.rows(db, sql).first?.values.first as? Data
    }

    private static func readMeta(_ url: URL, key: String = "cra_safe_storage") -> String? {
        guard let db = openDB(url, flags: SQLITE_OPEN_READONLY) else { return nil }
        defer { sqlite3_close(db) }
        return SQLite.rows(db, "SELECT value FROM meta WHERE key = '\(key)'").first?["value"] as? String
    }

    private static func createCookiesDB(at profileDir: URL, plaintext: String, withMeta: Bool = true) throws -> URL {
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = profileDir.appendingPathComponent("Cookies")
        guard let db = openDB(url) else {
            throw NSError(domain: "SafeStorageTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot open Cookies"])
        }
        defer { sqlite3_close(db) }
        if withMeta {
            expect(exec(db, "CREATE TABLE meta (key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);"), "create meta")
        }
        expect(exec(db, "CREATE TABLE cookies (name TEXT, encrypted_value BLOB);"), "create cookies")
        let encrypted = ChromiumCrypto.encrypt(Data(plaintext.utf8), key: mockKey)
        expect(insertBlob(db, sql: "INSERT INTO cookies (name, encrypted_value) VALUES ('sid', ?)", blob: encrypted), "insert cookie")
        return url
    }

    // Bug 1: After migrate(to:) commits all DBs under the Keychain key, a real OS marker
    // createFile failure (root chmod 0o555 while Default remains 0o700 writable) must still
    // set usesKeychain = true and key = newKey so Chromium never launches with --use-mock-keychain.
    private static func markerWriteFailureStillSetsUsesKeychain() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "secret-cookie")
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
            // Verify the marker really cannot be created by the OS (skip only if running as root).
            guard getuid() != 0 else { return }

            SafeStorage.prepare(profileIsFree: true, root: root, canMigrate: { true }, readSecret: { testSecret })

            let markerExists = FileManager.default.fileExists(atPath: root.appendingPathComponent(SafeStorage.markerName).path)
            expect(!markerExists, "marker file should not exist on 0o555 root")

            let stored = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(stored.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("secret-cookie".utf8),
                   "DB must already be re-encrypted with newKey")
            expect(readMeta(cookies) == "keychain", "meta marker must be written inside Cookies DB")
            expect(SafeStorage.usesKeychain, "usesKeychain must be true even when marker createFile fails")
            expect(SafeStorage.key == newKey, "SafeStorage.key must equal newKey even when marker createFile fails")

            // On a subsequent launch once root is writable again, prepare retries safely without double-encrypting.
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            SafeStorage.prepare(profileIsFree: true, root: root, canMigrate: { true }, readSecret: { testSecret })
            expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(SafeStorage.markerName).path),
                   "marker file created on retry once root is writable")
            expect(SafeStorage.usesKeychain, "usesKeychain remains true after retry")
            expect(SafeStorage.key == newKey, "SafeStorage.key remains newKey after retry")
            let storedAfterRetry = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(storedAfterRetry.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("secret-cookie".utf8),
                   "retry must not double-encrypt already-migrated DB")
        }
    }

    private static func prepareWithAndWithoutMarkerWhenProfileBusy() throws {
        try withTempDir { root in
            SafeStorage.prepare(profileIsFree: false, root: root, canMigrate: { true }, readSecret: { testSecret })
            expect(!SafeStorage.usesKeychain, "without marker and busy profile, usesKeychain is false")
            expect(SafeStorage.key == mockKey, "without marker, key is mockKey")

            let marker = root.appendingPathComponent(SafeStorage.markerName)
            expect(FileManager.default.createFile(atPath: marker.path, contents: Data()), "create marker")
            var calledReadSecret = false
            SafeStorage.prepare(profileIsFree: false, root: root, canMigrate: { false }, readSecret: {
                calledReadSecret = true
                return testSecret
            })
            expect(SafeStorage.usesKeychain, "with marker, usesKeychain is true")
            expect(!calledReadSecret, "with marker, prepare must defer Keychain lookup")
        }
    }

    private static func prepareSkipsWhenNotEligibleOrNoSecret() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "stay-mock")
            SafeStorage.prepare(profileIsFree: true, root: root, canMigrate: { false }, readSecret: { testSecret })
            expect(!SafeStorage.usesKeychain, "ineligible build must stay on mock keychain")
            let after1 = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after1.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("stay-mock".utf8), "cookie untouched")

            SafeStorage.prepare(profileIsFree: true, root: root, canMigrate: { true }, readSecret: { nil })
            expect(!SafeStorage.usesKeychain, "nil secret must stay on mock keychain")
            let after2 = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after2.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("stay-mock".utf8), "cookie still untouched")
        }
    }

    private static func prepareWithMissingRootSucceedsAndWritesMarker() throws {
        try withTempDir { base in
            let missingRoot = base.appendingPathComponent("NoSuchChromiumDir", isDirectory: true)
            SafeStorage.prepare(profileIsFree: true, root: missingRoot, canMigrate: { true }, readSecret: { testSecret })
            expect(SafeStorage.usesKeychain, "missing root migrates cleanly and enables keychain")
            expect(SafeStorage.key == newKey, "missing root sets key to newKey")
            expect(FileManager.default.fileExists(atPath: missingRoot.appendingPathComponent(SafeStorage.markerName).path),
                   "marker written after missing root prepare")
        }
    }

    private static func migrateNormalDBAndSkipsAlreadyMigrated() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "hello-v10")
            expect(SafeStorage.migrate(to: newKey, in: root), "first migrate succeeds")
            let migrated = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(migrated.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("hello-v10".utf8),
                   "value decrypted with newKey")
            expect(readMeta(cookies) == "keychain", "meta row recorded")

            // Insert a row encrypted with mockKey after migration; a second run must skip the DB.
            if let db = openDB(cookies, flags: SQLITE_OPEN_READWRITE) {
                let late = ChromiumCrypto.encrypt(Data("should-not-touch".utf8), key: mockKey)
                expect(insertBlob(db, sql: "INSERT INTO cookies (name, encrypted_value) VALUES ('late', ?)", blob: late), "insert late")
                sqlite3_close(db)
            }
            expect(SafeStorage.migrate(to: newKey, in: root), "second migrate succeeds")
            let lateAfter = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'late'")
            expect(lateAfter.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("should-not-touch".utf8),
                   "already-migrated DB must be skipped")
        }
    }

    // Critical edge case: WITHOUT ROWID, STRICT + WITHOUT ROWID, VIEW, VIRTUAL (fts5), and STRICT rowid tables.
    private static func migrateSkipsWithoutRowidVirtualAndViewTables() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "normal-row")
            if let db = openDB(cookies, flags: SQLITE_OPEN_READWRITE) {
                expect(exec(db, "CREATE TABLE wr_tbl (k TEXT PRIMARY KEY, v BLOB) WITHOUT ROWID;"), "create wr_tbl")
                expect(exec(db, "CREATE TABLE wr_strict (k TEXT PRIMARY KEY, v BLOB) STRICT, WITHOUT ROWID;"), "create wr_strict")
                expect(exec(db, "CREATE TABLE strict_rowid (k INTEGER PRIMARY KEY, v BLOB) STRICT;"), "create strict_rowid")
                expect(exec(db, "CREATE VIEW v_cookies AS SELECT name, encrypted_value FROM cookies;"), "create view")
                _ = exec(db, "CREATE VIRTUAL TABLE vt_fts USING fts5(a, b);")
                let encStrict = ChromiumCrypto.encrypt(Data("strict-val".utf8), key: mockKey)
                expect(insertBlob(db, sql: "INSERT INTO strict_rowid (k, v) VALUES (1, ?)", blob: encStrict), "insert strict_rowid")
                sqlite3_close(db)
            }

            expect(SafeStorage.migrate(to: newKey, in: root), "migrate must succeed with WITHOUT ROWID, view, and virtual tables")
            let cVal = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(cVal.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("normal-row".utf8), "cookies row re-encrypted")
            let sVal = readBlob(cookies, sql: "SELECT v FROM strict_rowid WHERE k = 1")
            expect(sVal.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("strict-val".utf8), "STRICT rowid row re-encrypted")
            expect(readMeta(cookies) == "keychain", "meta marker recorded")
        }
    }

    private static func migrateHandlesQuotedTableAndColumnNames() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "std")
            if let db = openDB(cookies, flags: SQLITE_OPEN_READWRITE) {
                expect(exec(db, "CREATE TABLE \"weird'table\" (\"col\"\"quote\" BLOB);"), "create quoted table")
                let enc = ChromiumCrypto.encrypt(Data("quoted-secret".utf8), key: mockKey)
                expect(insertBlob(db, sql: "INSERT INTO \"weird'table\" (\"col\"\"quote\") VALUES (?)", blob: enc), "insert quoted blob")
                sqlite3_close(db)
            }

            expect(SafeStorage.migrate(to: newKey, in: root), "migrate must handle quotes in table and column names")
            let val = readBlob(cookies, sql: "SELECT \"col\"\"quote\" FROM \"weird'table\"")
            expect(val.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("quoted-secret".utf8), "quoted blob re-encrypted")
        }
    }

    private static func migrateWithoutMetaTableSucceeds() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "no-meta-secret", withMeta: false)
            expect(SafeStorage.migrate(to: newKey, in: root), "migrate succeeds without meta table")
            let val = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(val.flatMap { ChromiumCrypto.decrypt($0, key: newKey) } == Data("no-meta-secret".utf8), "row re-encrypted without meta")
        }
    }

    // Bug 2: If a second DB has a broken meta table (SELECT 1 FROM meta WHERE key = ... fails)
    // or is corrupt, migrate must return false and roll back the first DB.
    private static func migrateFailsAndRollsBackOnCorruptOrWrongMeta() throws {
        try withTempDir { root in
            let profile = root.appendingPathComponent("Default")
            let cookies = try createCookiesDB(at: profile, plaintext: "must-rollback")
            let loginURL = profile.appendingPathComponent("Login Data")
            guard let loginDB = openDB(loginURL) else {
                expect(false, "create Login Data")
                return
            }
            expect(exec(loginDB, "CREATE TABLE meta (wrong_col TEXT);"), "create wrong meta")
            sqlite3_close(loginDB)

            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail when meta query errors")
            let after = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("must-rollback".utf8),
                   "Cookies must be rolled back to mockKey")
            expect(readMeta(cookies) == nil, "Cookies meta must not be written after rollback")

            // Replace Login Data with garbage bytes (corrupt DB).
            try Data("not a sqlite database at all".utf8).write(to: loginURL)
            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail on corrupt DB")
            let afterCorrupt = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(afterCorrupt.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("must-rollback".utf8),
                   "Cookies must remain mockKey after corrupt DB failure")
            expect(readMeta(cookies) == nil, "Cookies meta must remain absent")
        }
    }

    private static func migrateFailsAndRollsBackOnLockedLaterDB() throws {
        try withTempDir { root in
            let profile = root.appendingPathComponent("Default")
            let cookies = try createCookiesDB(at: profile, plaintext: "rollback-on-lock")
            let loginURL = profile.appendingPathComponent("Login Data")
            guard let locker = openDB(loginURL) else {
                expect(false, "create Login Data")
                return
            }
            defer {
                _ = exec(locker, "ROLLBACK")
                sqlite3_close(locker)
            }
            expect(exec(locker, "CREATE TABLE meta (key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);"), "meta")
            expect(exec(locker, "BEGIN EXCLUSIVE"), "hold exclusive lock")

            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail when Login Data is locked")
            let after = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("rollback-on-lock".utf8),
                   "Cookies rolled back when later DB is locked")
            expect(readMeta(cookies) == nil, "Cookies meta absent after lock rollback")
        }
    }

    private static func migrateFailsAndRollsBackOnUnopenableLaterDB() throws {
        try withTempDir { root in
            guard getuid() != 0 else { return }
            let profile = root.appendingPathComponent("Default")
            let cookies = try createCookiesDB(at: profile, plaintext: "rollback-on-open")
            let loginURL = profile.appendingPathComponent("Login Data")
            try FileManager.default.createDirectory(at: loginURL, withIntermediateDirectories: true)

            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail when later DB cannot be opened")
            let after = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("rollback-on-open".utf8),
                   "Cookies rolled back when later DB cannot be opened")
            expect(readMeta(cookies) == nil, "Cookies meta absent after open failure rollback")
        }
    }

    private static func migrateFailsOnUnreadableRoot() throws {
        try withTempDir { root in
            guard getuid() != 0 else { return }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: root.path)
            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail when root exists but cannot be listed")
        }
    }

    // Bug 2 direct unit check: SQLite.read returning complete == false in reencrypt MUST return nil.
    private static func reencryptReturnsNilOnSqliteReadErrors() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "val")

            let cases: [(String, DenyReadState)] = [
                ("pragma_table_list", DenyReadState(action: SQLITE_PRAGMA, arg1: "table_list")),
                ("pragma_table_info", DenyReadState(action: SQLITE_PRAGMA, arg1: "table_info")),
                ("row_select", DenyReadState(action: SQLITE_READ, arg1: "cookies", arg2: "encrypted_value")),
            ]
            for (label, state) in cases {
                guard let db = openDB(cookies, flags: SQLITE_OPEN_READWRITE) else {
                    expect(false, "open db for \(label)")
                    continue
                }
                let result: Int? = withExtendedLifetime(state) {
                    let ptr = Unmanaged.passUnretained(state).toOpaque()
                    sqlite3_set_authorizer(db, denyAuthorizer, ptr)
                    defer { sqlite3_set_authorizer(db, nil, nil) }
                    return SafeStorage.reencrypt(db, from: mockKey, to: newKey)
                }
                sqlite3_close(db)
                expect(state.denied, "authorizer should have fired for \(label)")
                expect(result == nil, "reencrypt must return nil when \(label) read fails (got \(String(describing: result)))")
            }
        }
    }

    private static func migrateFailsAndRollsBackOnCorruptPendingCredentials() throws {
        try withTempDir { root in
            let cookies = try createCookiesDB(at: root.appendingPathComponent("Default"), plaintext: "pending-rollback")
            try Data("not valid json".utf8).write(to: CredentialImport.pendingFile)
            expect(!SafeStorage.migrate(to: newKey, in: root), "migrate must fail when pending credentials cannot be re-encrypted")
            let after = readBlob(cookies, sql: "SELECT encrypted_value FROM cookies WHERE name = 'sid'")
            expect(after.flatMap { ChromiumCrypto.decrypt($0, key: mockKey) } == Data("pending-rollback".utf8),
                   "Cookies must roll back to mockKey when reencryptPending fails")
            expect(readMeta(cookies) == nil, "Cookies meta must remain absent after pending failure rollback")
        }
    }
}
