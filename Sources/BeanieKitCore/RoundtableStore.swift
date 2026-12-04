import Foundation
import CSQLite
import Darwin

/// Each operation opens and closes its connection on this actor, away from the UI thread.
public actor RoundtableStore {
    public let root: URL
    public nonisolated let projectID: UUID?
    private let createProjectStorage: Bool
    public init(root: URL, projectID: UUID? = nil, createProjectStorage: Bool = false) {
        self.root=root; self.projectID=projectID; self.createProjectStorage=createProjectStorage
    }

    private func database() throws -> OpaquePointer {
        let root = try Workspace.validate(root.path)
        let fm = FileManager.default
        var folder = root
        let components = projectID.map {["local-data", "project-contexts", $0.uuidString, "roundtable"]} ?? ["local-data", "roundtable"]
        for component in components {
            folder.appendPathComponent(component)
            // Roundtable and Guardian have separate actors and can initialize together.
            // An existing entry still needs the same no-link/type validation after a creation race.
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            } catch let error as CocoaError where error.code == .fileWriteFileExists { }
            let attrs = try fm.attributesOfItem(atPath: folder.path)
            guard attrs[.type] as? FileAttributeType == .typeDirectory else {
                throw SessionStoreError.invalid("Session storage must be a real directory inside this workspace.")
            }
        }
        let file = folder.appendingPathComponent("sessions.sqlite")
        // Also reject redirected sidecars; SQLite can open these during a transaction.
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let path = file.path + suffix
            var info = stat()
            if lstat(path, &info) == 0 {
                guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else {
                    throw SessionStoreError.invalid("Session storage cannot use linked or redirected files.")
                }
            } else if errno != ENOENT {
                throw SessionStoreError.invalid("Could not verify session storage. Existing files were kept.")
            }
        }
        // Foundation may abbreviate /private/var to /var on macOS. SQLite's
        // NOFOLLOW flag also checks ancestors, so use the POSIX canonical path.
        guard let resolved = realpath(folder.path, nil) else {
            throw SessionStoreError.invalid("Could not resolve the session storage directory.")
        }
        let openPath = String(cString: resolved) + "/sessions.sqlite"
        free(resolved)
        let existed = fm.fileExists(atPath: file.path)
        guard projectID == nil || existed || createProjectStorage else { throw SessionStoreError.invalid("This project’s saved storage is missing. No empty replacement was created.") }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(openPath, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK,
              let db = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unavailable handle"
            if let handle { sqlite3_close(handle) }
            throw SessionStoreError.invalid("Could not open local session storage: \(message). Check workspace access.")
        }
        do {
            sqlite3_busy_timeout(db, 2000)
            if !existed { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            let version = try scalar(db, "PRAGMA user_version")
            guard projectID == nil || !existed || version != 0 else {throw SessionStoreError.invalid("Project storage is empty or unrecognized. No replacement was initialized.")}
            if version > 0 { try checkProjectIdentity(db) }
            guard version <= 7 else { throw SessionStoreError.invalid("Session storage needs a newer BeanieKit version. Existing data was kept.") }
            if version == 0 {
                try execute(db, "BEGIN IMMEDIATE")
                do {
                    // Never adopt an unknown database that happens to use schema version zero.
                    let lockedVersion = try scalar(db, "PRAGMA user_version")
                    if lockedVersion == 0 {
                        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE name NOT LIKE 'sqlite_%'") == 0 else {
                            throw SessionStoreError.invalid("Unrecognized session database. Existing data was kept.")
                        }
                        try execute(db, "CREATE TABLE sessions (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
                        try execute(db, "PRAGMA user_version = 7")
                        if let projectID {
                            try execute(db, "CREATE TABLE project_identity (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL, project_uuid TEXT NOT NULL)")
                            let identity=try statement(db,"INSERT INTO project_identity VALUES (1,1,?)")
                            defer {sqlite3_finalize(identity)}
                            try bind(projectID.uuidString,to:identity,at:1,db:db)
                            guard sqlite3_step(identity)==SQLITE_DONE else {throw failure(db)}
                        }
                    } else if lockedVersion != 7 {
                        throw SessionStoreError.invalid("Session storage changed during initialization. Existing data was kept.")
                    }
                    try execute(db, "COMMIT")
                } catch { try? execute(db, "ROLLBACK"); throw error }
            }
            if (1...6).contains(version) {
                let check = try statement(db, "SELECT id, revision, payload FROM sessions LIMIT 0")
                sqlite3_finalize(check)
                _ = try SQLiteBackup.beforeMigration(db, database: URL(fileURLWithPath: openPath), fromVersion: version)
                try execute(db, "BEGIN IMMEDIATE")
                do {
                    let lockedVersion = try scalar(db, "PRAGMA user_version")
                    guard (1...7).contains(lockedVersion) else {
                        throw SessionStoreError.invalid("Session storage changed to an unsupported version. Existing data was kept.")
                    }
                    if lockedVersion < 7 { try execute(db, "PRAGMA user_version = 7") }
                    try execute(db, "COMMIT")
                } catch { try? execute(db, "ROLLBACK"); throw error }
            }
            try checkProjectIdentity(db)
            return db
        } catch { sqlite3_close(db); throw error }
    }

    private func checkProjectIdentity(_ db: OpaquePointer) throws {
        let exists=try scalar(db,"SELECT count(*) FROM sqlite_master WHERE type='table' AND name='project_identity'")==1
        guard let projectID else {
            guard !exists else {throw SessionStoreError.invalid("Project storage cannot be opened as Earlier workspace.")};return
        }
        guard exists else {throw SessionStoreError.invalid("Project storage identity is missing. Existing files were kept.")}
        let stmt=try statement(db,"SELECT version,project_uuid FROM project_identity WHERE id=1")
        defer {sqlite3_finalize(stmt)}
        guard try scalar(db,"SELECT count(*) FROM project_identity")==1,sqlite3_step(stmt)==SQLITE_ROW,
              sqlite3_column_int(stmt,0)==1,let identity=sqlite3_column_text(stmt,1),String(cString:identity)==projectID.uuidString else {
            throw SessionStoreError.invalid("Project storage belongs to a different project or version. Existing files were kept.")
        }
    }

    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure(db) }
    }
    private func failure(_ db: OpaquePointer) -> SessionStoreError {
        // SQLite errors contain no payloads or credentials.
        .invalid("Local session storage: \(String(cString: sqlite3_errmsg(db))). Existing sessions were kept.")
    }
    private func statement(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure(db) }
        return stmt
    }
    private func scalar(_ db: OpaquePointer, _ sql: String) throws -> Int {
        let stmt = try statement(db, sql); defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure(db) }
        return Int(sqlite3_column_int(stmt, 0))
    }
    private func bind(_ text: String, to stmt: OpaquePointer, at index: Int32, db: OpaquePointer) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, index, text, -1, transient) == SQLITE_OK else { throw failure(db) }
    }
    private func decode(_ stmt: OpaquePointer) throws -> RoundtableSession {
        guard let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 2_000_000 else {
            throw SessionStoreError.invalid("A saved session is unreadable. Existing data was kept.")
        }
        do {
            let value = try JSONDecoder().decode(RoundtableSession.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == value.revision else {
                throw SessionStoreError.invalid("Saved session metadata does not match its content.")
            }
            return value
        } catch { throw SessionStoreError.invalid("A saved session could not be read: \(error.localizedDescription) Existing data was kept.") }
    }

    public func list() throws -> [SessionSummary] {
        let db = try database(); defer { sqlite3_close(db) }
        let stmt = try statement(db, "SELECT id, revision, payload FROM sessions"); defer { sqlite3_finalize(stmt) }
        var values: [SessionSummary] = []
        while true {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw failure(db) }
            let value = try decode(stmt)
            values.append(SessionSummary(id: value.id, title: value.title, updatedAt: value.updatedAt, hasPreview: value.previewJSON != nil))
        }
        return values.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }

    public func load(_ id: UUID) throws -> RoundtableSession {
        let db = try database(); defer { sqlite3_close(db) }
        let stmt = try statement(db, "SELECT id, revision, payload FROM sessions WHERE id = ?"); defer { sqlite3_finalize(stmt) }
        try bind(id.uuidString, to: stmt, at: 1, db: db)
        let result = sqlite3_step(stmt)
        guard result == SQLITE_ROW else {
            if result == SQLITE_DONE { throw SessionStoreError.invalid("This session no longer exists in this workspace.") }
            throw failure(db)
        }
        return try decode(stmt)
    }

    @discardableResult public func save(_ session: RoundtableSession, matchingProjectMemory expected: ProjectMemory? = nil,
                                       matchingFollowUp followUp: RoundtableFollowUp? = nil,
                                       matchingSourceReview sourceReview: ProjectSourceReview? = nil) throws -> RoundtableSession {
        try session.validate()
        try expected?.validate()
        if let followUp {
            guard expected == nil, session == (try followUp.makeSession()) else {
                throw SessionStoreError.invalid("Follow-up creation requires its exact fresh reviewed session.")
            }
            try Task.checkCancellation()
        }
        if let sourceReview {
            try Task.checkCancellation(); try sourceReview.validate()
            guard expected == nil, followUp == nil, session == (try sourceReview.origin.makeSession()) else {
                throw SessionStoreError.invalid("Source review requires its exact fresh session. Nothing was saved.")
            }
        }
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            if let sourceReview {
                guard try projectWork(sourceReview.work.id, db: db) == sourceReview.work else {
                    throw SessionStoreError.invalid("Saved work changed. Reload it and review the source context again.")
                }
                try sourceReview.recheckFiles(); try Task.checkCancellation()
            }
            if let followUp { try checkFollowUpSource(followUp, db: db); try Task.checkCancellation() }
            if let expected, try projectMemory(expected.profileID, db: db) != expected {
                throw SessionStoreError.invalid("Project memory changed. Cancel, reload memory and review the selected context again.")
            }
            var saved = session
            saved.payloadVersion = saved.requiredPayloadVersion
            saved.revision += 1; saved.updatedAt = Date()
            let payload = try JSONEncoder().encode(saved)
            guard payload.count <= 2_000_000 else {
                throw SessionStoreError.invalid("This session is too large after encoding. Shorten the question or notes before saving.")
            }
            let sql = session.revision == 0
                ? "INSERT INTO sessions (payload, id, revision) VALUES (?, ?, ?)"
                : "UPDATE sessions SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4"
            let stmt = try statement(db, sql); defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = payload.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db)
            sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if session.revision != 0 { sqlite3_bind_int64(stmt, 4, Int64(session.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            guard sqlite3_changes(db) == 1 else {
                throw SessionStoreError.invalid("This session changed in another window. Reopen it, or save your draft as a new session.")
            }
            if let followUp { try insertFollowUp(followUp, db: db); try Task.checkCancellation() }
            if let sourceReview { try insertSourceContext(sourceReview.origin, db: db); try Task.checkCancellation() }
            try execute(db, "COMMIT")
            return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Lazy immutable lineage. Older session rows and schema/payload version 7 stay intact.
extension RoundtableStore {
    public func followUp(for id: UUID) throws -> RoundtableFollowUp? {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='roundtable_followups'") == 1 else { return nil }
        let stmt = try statement(db, "SELECT child_id, source_id, payload FROM roundtable_followups WHERE child_id = ?")
        defer { sqlite3_finalize(stmt) }; try bind(id.uuidString, to: stmt, at: 1, db: db)
        let code = sqlite3_step(stmt)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 32_768 else {
            throw SessionStoreError.invalid("Follow-up origin is unreadable. Session data was kept.")
        }
        let value = try JSONDecoder().decode(RoundtableFollowUp.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
        try value.validate()
        guard let child = sqlite3_column_text(stmt, 0), String(cString: child) == value.id.uuidString,
              let source = sqlite3_column_text(stmt, 1), String(cString: source) == value.source.sessionID.uuidString else {
            throw SessionStoreError.invalid("Follow-up origin metadata does not match. Session data was kept.")
        }
        return value
    }
    private func checkFollowUpSource(_ followUp: RoundtableFollowUp, db: OpaquePointer) throws {
        let stmt = try statement(db, "SELECT id, revision, payload FROM sessions WHERE id = ?")
        defer { sqlite3_finalize(stmt) }; try bind(followUp.source.sessionID.uuidString, to: stmt, at: 1, db: db)
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw SessionStoreError.invalid("The selected source session is unavailable. Reload the source and review again.") }
        let source = try decode(stmt)
        guard try ProjectDecisionReference(session: source, decisionID: followUp.source.decision.id) == followUp.source,
              source.mode == followUp.mode, source.teamConfiguration == followUp.team else {
            throw SessionStoreError.invalid("The saved source changed. Reload it and review the decision and saved setup again; your next question was kept.")
        }
    }
    private func insertFollowUp(_ followUp: RoundtableFollowUp, db: OpaquePointer) throws {
        let data = try JSONEncoder().encode(followUp)
        guard data.count <= 32_768 else { throw SessionStoreError.invalid("Follow-up record exceeds 32 KB. Nothing was saved.") }
        try execute(db, "CREATE TABLE IF NOT EXISTS roundtable_followups (child_id TEXT PRIMARY KEY NOT NULL, source_id TEXT NOT NULL, payload BLOB NOT NULL)")
        guard try scalar(db, "SELECT count(*) FROM roundtable_followups") < 128 else {
            throw SessionStoreError.invalid("This workspace has 128 follow-up records. Existing sessions were kept.")
        }
        let stmt = try statement(db, "INSERT INTO roundtable_followups (child_id, source_id, payload) VALUES (?, ?, ?)")
        defer { sqlite3_finalize(stmt) }
        try bind(followUp.id.uuidString, to: stmt, at: 1, db: db)
        try bind(followUp.source.sessionID.uuidString, to: stmt, at: 2, db: db)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
    }
}

// Additive, lazy fixture table. Roundtable schema and payload version stay at 6.
extension RoundtableStore {
    public func guardianJobs() throws -> [GuardianJob] {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='guardian_fixture_jobs'") == 1 else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload FROM guardian_fixture_jobs LIMIT 21")
        defer { sqlite3_finalize(stmt) }
        var values: [GuardianJob] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 65_536 else { throw failure(db) }
            let job = try JSONDecoder().decode(GuardianJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try job.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == job.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == job.revision else { throw SessionStoreError.invalid("Sample job metadata mismatch.") }
            values.append(job)
        }
        guard values.count <= 20 else { throw SessionStoreError.invalid("Sample job limit exceeded. Existing records were kept.") }
        return values.sorted { $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveGuardianJob(_ job: GuardianJob) throws -> GuardianJob {
        try job.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS guardian_fixture_jobs (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if job.revision == 0, try scalar(db, "SELECT count(*) FROM guardian_fixture_jobs") >= 20 { throw SessionStoreError.invalid("Twenty sample jobs reached. No records or files were removed.") }
            var saved = job; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 65_536 else { throw SessionStoreError.invalid("Sample job is too large. Existing data was kept.") }
            let stmt = try statement(db, job.revision == 0
                ? "INSERT INTO guardian_fixture_jobs (payload, id, revision) VALUES (?, ?, ?)"
                : "UPDATE guardian_fixture_jobs SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db)
            sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if job.revision > 0 { sqlite3_bind_int64(stmt, 4, Int64(job.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("Sample job changed in another window. Reopen it; no action was retried.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Read-only archive previews have their own bounded record type; never pass them to the execution worker.
extension RoundtableStore {
    public func archivePlans() throws -> [GuardianArchivePlan] {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='guardian_archive_plans'") == 1 else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload FROM guardian_archive_plans LIMIT 21")
        defer { sqlite3_finalize(stmt) }
        var result: [GuardianArchivePlan] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 524_288 else { throw failure(db) }
            let value = try JSONDecoder().decode(GuardianArchivePlan.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == value.revision else { throw SessionStoreError.invalid("Saved archive-plan metadata mismatch.") }
            result.append(value)
        }
        guard result.count <= 20 else { throw SessionStoreError.invalid("Saved archive-plan limit exceeded.") }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveArchivePlan(_ plan: GuardianArchivePlan) throws -> GuardianArchivePlan {
        try plan.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS guardian_archive_plans (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if plan.revision == 0, try scalar(db, "SELECT count(*) FROM guardian_archive_plans") >= 20 { throw SessionStoreError.invalid("Twenty saved plans reached. No records were removed.") }
            var saved = plan; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 524_288 else { throw SessionStoreError.invalid("Archive plan exceeds the local record limit.") }
            let stmt = try statement(db, plan.revision == 0
                ? "INSERT INTO guardian_archive_plans (payload, id, revision) VALUES (?, ?, ?)"
                : "UPDATE guardian_archive_plans SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db)
            sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if plan.revision > 0 { sqlite3_bind_int64(stmt, 4, Int64(plan.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("This archive plan changed in another window. Reload before checking again.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}


// Copy attempts have immutable specs and one attempt per saved plan. Session schema stays v6.
extension RoundtableStore {
    public func guardianCopies() throws -> [GuardianCopyJob] {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='guardian_plan_copies'") == 1 else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload, plan_id FROM guardian_plan_copies LIMIT 21")
        defer { sqlite3_finalize(stmt) }
        var result: [GuardianCopyJob] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 131072 else { throw failure(db) }
            let value = try JSONDecoder().decode(GuardianCopyJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  let planID = sqlite3_column_text(stmt, 3), String(cString: planID) == value.planID?.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == value.revision else { throw SessionStoreError.invalid("Copy record metadata mismatch.") }
            result.append(value)
        }
        guard result.count <= 20, Set(result.compactMap(\.planID)).count == result.count else { throw SessionStoreError.invalid("Copy attempt limit or identity mismatch. Existing records were kept.") }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveGuardianCopy(_ job: GuardianCopyJob) throws -> GuardianCopyJob {
        try job.validate()
        guard let details = job.details else { throw SessionStoreError.invalid("Copy specification unavailable.") }
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS guardian_plan_copies (id TEXT PRIMARY KEY NOT NULL, plan_id TEXT UNIQUE NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if job.revision == 0 {
                guard job.state == .running, job.evidence.isEmpty, try scalar(db, "SELECT count(*) FROM guardian_plan_copies") < 20 else { throw SessionStoreError.invalid("Copy attempt unavailable or limit reached.") }
                let check = try statement(db, "SELECT revision, payload FROM guardian_archive_plans WHERE id = ?")
                defer { sqlite3_finalize(check) }
                try bind(details.planID.uuidString, to: check, at: 1, db: db)
                guard sqlite3_step(check) == SQLITE_ROW, Int(sqlite3_column_int64(check, 0)) == job.planRevision,
                      let bytes = sqlite3_column_blob(check, 1), sqlite3_column_bytes(check, 1) <= 524288 else { throw SessionStoreError.invalid("Saved plan changed. Reload and review again.") }
                let plan = try JSONDecoder().decode(GuardianArchivePlan.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(check, 1))))
                try plan.validate()
                let expected = try GuardianCopyJob(plan: plan)
                guard plan.id == details.planID, expected.spec == job.spec else { throw SessionStoreError.invalid("Copy does not match the saved plan.") }
            } else {
                let check = try statement(db, "SELECT payload, plan_id FROM guardian_plan_copies WHERE id = ? AND revision = ?")
                defer { sqlite3_finalize(check) }
                try bind(job.id.uuidString, to: check, at: 1, db: db); sqlite3_bind_int64(check, 2, Int64(job.revision))
                guard sqlite3_step(check) == SQLITE_ROW, let bytes = sqlite3_column_blob(check, 0), sqlite3_column_bytes(check, 0) <= 131072 else { throw SessionStoreError.invalid("Copy changed in another window. Reload; no action was retried.") }
                let old = try JSONDecoder().decode(GuardianCopyJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(check, 0))))
                try old.validate()
                guard let planID = sqlite3_column_text(check, 1), String(cString: planID) == details.planID.uuidString,
                      old.spec == job.spec, old.specHash == job.specHash, old.planRevision == job.planRevision, old.createdAt == job.createdAt else { throw SessionStoreError.invalid("Original copy specification cannot change.") }
            }
            var saved = job; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 131072 else { throw SessionStoreError.invalid("Copy record exceeds its limit.") }
            let stmt = try statement(db, job.revision == 0
                ? "INSERT INTO guardian_plan_copies (payload, id, revision, plan_id) VALUES (?, ?, ?, ?)"
                : "UPDATE guardian_plan_copies SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db); sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if job.revision == 0 { try bind(details.planID.uuidString, to: stmt, at: 4, db: db) }
            else { sqlite3_bind_int64(stmt, 4, Int64(job.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw SessionStoreError.invalid("A copy attempt already exists or could not be saved. No copy was dispatched again.") }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("Copy record conflict. Reload before further action.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Additive bounded restore records; existing plan/copy/session payloads remain unchanged.
extension RoundtableStore {
    public func guardianRestores() throws -> [GuardianRestoreJob] {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='guardian_plan_restores'") == 1 else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload, copy_id FROM guardian_plan_restores LIMIT 21")
        defer { sqlite3_finalize(stmt) }; var result: [GuardianRestoreJob] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 196608 else { throw failure(db) }
            let value = try JSONDecoder().decode(GuardianRestoreJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  let copyID = sqlite3_column_text(stmt, 3), String(cString: copyID) == value.copyID?.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == value.revision else { throw SessionStoreError.invalid("Restore metadata mismatch.") }
            result.append(value)
        }
        guard result.count <= 20, Set(result.compactMap(\.copyID)).count == result.count else { throw SessionStoreError.invalid("Restore limit or identity mismatch.") }
        return result.sorted { $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveGuardianRestore(_ job: GuardianRestoreJob) throws -> GuardianRestoreJob {
        try job.validate()
        guard let details = job.details else { throw SessionStoreError.invalid("Restore specification unavailable.") }
        let db = try database(); defer { sqlite3_close(db) }; try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS guardian_plan_restores (id TEXT PRIMARY KEY NOT NULL, copy_id TEXT UNIQUE NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if job.revision == 0 {
                guard job.state == .running, job.evidence.isEmpty, try scalar(db, "SELECT count(*) FROM guardian_plan_restores") < 20 else { throw SessionStoreError.invalid("Restore attempt unavailable or limit reached.") }
                let check = try statement(db, "SELECT revision, payload FROM guardian_plan_copies WHERE id = ?")
                defer { sqlite3_finalize(check) }; try bind(details.source.copyID.uuidString, to: check, at: 1, db: db)
                guard sqlite3_step(check) == SQLITE_ROW, Int(sqlite3_column_int64(check, 0)) == job.copyRevision,
                      let bytes = sqlite3_column_blob(check, 1), sqlite3_column_bytes(check, 1) <= 131072 else { throw SessionStoreError.invalid("Verified copy changed. Reload and prepare a new review.") }
                let copy = try JSONDecoder().decode(GuardianCopyJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(check, 1))))
                _ = try GuardianRestoreJob(id: job.id, copy: copy, target: details.target, spec: job.spec, hash: job.specHash)
            } else {
                let check = try statement(db, "SELECT payload, copy_id FROM guardian_plan_restores WHERE id = ? AND revision = ?")
                defer { sqlite3_finalize(check) }; try bind(job.id.uuidString, to: check, at: 1, db: db); sqlite3_bind_int64(check, 2, Int64(job.revision))
                guard sqlite3_step(check) == SQLITE_ROW, let bytes = sqlite3_column_blob(check, 0), sqlite3_column_bytes(check, 0) <= 196608 else { throw SessionStoreError.invalid("Restore changed in another window. Reload; nothing was retried.") }
                let old = try JSONDecoder().decode(GuardianRestoreJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(check, 0))))
                try old.validate()
                guard let copyID = sqlite3_column_text(check, 1), String(cString: copyID) == details.source.copyID.uuidString,
                      old.spec == job.spec, old.specHash == job.specHash, old.copyRevision == job.copyRevision, old.createdAt == job.createdAt else { throw SessionStoreError.invalid("Original restore specification cannot change.") }
            }
            var saved = job; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 196608 else { throw SessionStoreError.invalid("Restore record exceeds its bound.") }
            let stmt = try statement(db, job.revision == 0
                ? "INSERT INTO guardian_plan_restores (payload, id, revision, copy_id) VALUES (?, ?, ?, ?)"
                : "UPDATE guardian_plan_restores SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db); sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if job.revision == 0 { try bind(details.source.copyID.uuidString, to: stmt, at: 4, db: db) }
            else { sqlite3_bind_int64(stmt, 4, Int64(job.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw SessionStoreError.invalid("A restore attempt already exists or could not be saved. No restore was dispatched again.") }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("Restore record conflict.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Additive UI implementation evidence, never an execution-permission record.
extension RoundtableStore {
    public func uiWorkerJobs() throws -> [UIWorkerJob] {
        let db = try database(); defer { sqlite3_close(db) }
        return try uiWorkerJobs(db: db)
    }
    private func uiWorkerJobs(db: OpaquePointer) throws -> [UIWorkerJob] {
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='ui_worker_jobs'") == 1 else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload FROM ui_worker_jobs LIMIT 21")
        defer { sqlite3_finalize(stmt) }
        var values: [UIWorkerJob] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 65_536 else { throw failure(db) }
            let job = try JSONDecoder().decode(UIWorkerJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try job.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == job.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == job.revision else { throw SessionStoreError.invalid("UI worker metadata mismatch.") }
            values.append(job)
        }
        guard values.count <= 20 else { throw SessionStoreError.invalid("UI worker limit exceeded. Existing records were kept.") }
        return values.sorted { $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveUIWorkerJob(_ job: UIWorkerJob) throws -> UIWorkerJob {
        try job.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS ui_worker_jobs (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if job.revision == 0, try scalar(db, "SELECT count(*) FROM ui_worker_jobs") >= 20 { throw SessionStoreError.invalid("Twenty UI workers reached. No records or files were removed.") }
            var saved = job; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 65_536 else { throw SessionStoreError.invalid("UI worker is too large. Existing data was kept.") }
            let stmt = try statement(db, job.revision == 0
                ? "INSERT INTO ui_worker_jobs (payload, id, revision) VALUES (?, ?, ?)"
                : "UPDATE ui_worker_jobs SET payload = ?, revision = ?3 WHERE id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db)
            sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if job.revision > 0 { sqlite3_bind_int64(stmt, 4, Int64(job.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("UI worker changed in another window. Reopen it; no action was retried.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Owner-created styles are separate from model/build jobs and grant no permission.
extension RoundtableStore {
    public func uiAppearanceVariants() throws -> [UIAppearanceVariant] {
        try Task.checkCancellation()
        let db = try database(); defer { sqlite3_close(db) }
        return try uiAppearanceVariants(db: db)
    }
    private func uiAppearanceVariants(db: OpaquePointer) throws -> [UIAppearanceVariant] {
        let tables = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ui_appearance_variants','ui_appearance_variant_format')")
        if tables == 0 { return [] }
        guard tables == 2, try scalar(db, "SELECT count(*) FROM ui_appearance_variant_format") == 1,
              try scalar(db, "SELECT version FROM ui_appearance_variant_format WHERE id=1") == 1 else {
            throw SessionStoreError.invalid("Local appearance variants need a compatible format. Existing records were kept.")
        }
        let stmt = try statement(db, "SELECT id, parent_id, payload FROM ui_appearance_variants LIMIT 65")
        defer { sqlite3_finalize(stmt) }
        var values: [UIAppearanceVariant] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 4096 else { throw failure(db) }
            let value = try JSONDecoder().decode(UIAppearanceVariant.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  let parent = sqlite3_column_text(stmt, 1), String(cString: parent) == value.parent.id.uuidString else {
                throw SessionStoreError.invalid("Local variant identity does not match. Existing records were kept.")
            }
            values.append(value)
        }
        guard values.count <= 64 else { throw SessionStoreError.invalid("Sixty-four local variants reached. No records were removed.") }
        try Task.checkCancellation()
        return values.sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt }
    }
    @discardableResult public func saveUIAppearanceVariant(_ variant: UIAppearanceVariant) throws -> UIAppearanceVariant {
        try Task.checkCancellation(); try variant.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let hasTables = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ui_appearance_variants','ui_appearance_variant_format')")
            if hasTables == 0 {
                try execute(db, "CREATE TABLE ui_appearance_variant_format (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL)")
                try execute(db, "INSERT INTO ui_appearance_variant_format (id,version) VALUES (1,1)")
                try execute(db, "CREATE TABLE ui_appearance_variants (id TEXT PRIMARY KEY NOT NULL, parent_id TEXT NOT NULL, payload BLOB NOT NULL)")
            }
            let current = try uiAppearanceVariants(db: db)
            guard current.count < 64, current.filter({ $0.parent.id == variant.parent.id }).count < 16,
                  !current.contains(where: { $0.id == variant.id }) else {
                throw SessionStoreError.invalid("This variant is already saved, or its local history limit was reached. Nothing was replaced.")
            }
            guard let parent = try uiWorkerJobs(db: db).first(where: { $0.id == variant.parent.id }), variant.parent.matches(parent) else {
                throw SessionStoreError.invalid("The original candidate changed or is missing. Keep these edits and reopen the current candidate before saving a new variant.")
            }
            let data = try JSONEncoder().encode(variant)
            let stmt = try statement(db, "INSERT INTO ui_appearance_variants (id,parent_id,payload) VALUES (?,?,?)")
            defer { sqlite3_finalize(stmt) }
            try bind(variant.id.uuidString, to: stmt, at: 1, db: db); try bind(variant.parent.id.uuidString, to: stmt, at: 2, db: db)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            try Task.checkCancellation(); try execute(db, "COMMIT")
            return variant
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Owner-edited build attempts, independent of model-worker provenance.
extension RoundtableStore {
    public func uiAppearanceBuilds() throws -> [UIAppearanceBuild] {
        try Task.checkCancellation()
        let db = try database(); defer { sqlite3_close(db) }
        return try uiAppearanceBuilds(db: db)
    }
    private func uiAppearanceBuilds(db: OpaquePointer) throws -> [UIAppearanceBuild] {
        let tables = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ui_appearance_builds','ui_appearance_build_format')")
        if tables == 0 { return [] }
        guard tables == 2, try scalar(db, "SELECT count(*) FROM ui_appearance_build_format") == 1,
              try scalar(db, "SELECT version FROM ui_appearance_build_format WHERE id=1") == 1 else {
            throw SessionStoreError.invalid("Local build history needs a compatible format. Existing evidence was kept.")
        }
        let stmt = try statement(db, "SELECT id,variant_id,revision,payload FROM ui_appearance_builds LIMIT 65")
        defer { sqlite3_finalize(stmt) }
        var values: [UIAppearanceBuild] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 3), sqlite3_column_bytes(stmt, 3) <= 12_288 else { throw failure(db) }
            let value = try JSONDecoder().decode(UIAppearanceBuild.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 3))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  let variant = sqlite3_column_text(stmt, 1), String(cString: variant) == value.variant.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 2)) == value.revision else { throw SessionStoreError.invalid("Local build metadata mismatch. Existing records were kept.") }
            values.append(value)
        }
        guard values.count <= 64 else { throw SessionStoreError.invalid("Local build history limit exceeded. No records were removed.") }
        return values.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
    @discardableResult public func saveUIAppearanceBuild(_ value: UIAppearanceBuild) throws -> UIAppearanceBuild {
        try Task.checkCancellation(); try value.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            if try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('ui_appearance_builds','ui_appearance_build_format')") == 0 {
                try execute(db, "CREATE TABLE ui_appearance_build_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL)")
                try execute(db, "INSERT INTO ui_appearance_build_format VALUES (1,1)")
                try execute(db, "CREATE TABLE ui_appearance_builds (id TEXT PRIMARY KEY NOT NULL,variant_id TEXT NOT NULL,revision INTEGER NOT NULL,payload BLOB NOT NULL)")
            }
            let current = try uiAppearanceBuilds(db: db)
            guard let variant = try uiAppearanceVariants(db: db).first(where: { $0.id == value.variant.id }), variant == value.variant else {
                throw SessionStoreError.invalid("The saved local variant changed or is missing. Existing builds were kept.")
            }
            if value.revision == 0 {
                guard value.state == "staging", value.manifestHash == nil, value.buildHash == nil,
                      current.count < 64, current.filter({ $0.variant.id == value.variant.id }).count < 4,
                      !current.contains(where: { $0.id == value.id }) else {
                    throw SessionStoreError.invalid("Local build already exists, or its limit was reached (4 per variant,64 per workspace). Nothing was replaced.")
                }
            } else {
                let transitions = ["staging":["awaitingBuild","failed","cancelled","interrupted"], "awaitingBuild":["building"], "building":["built","failed","cancelled","interrupted"]]
                guard let previous = current.first(where: { $0.id == value.id }), previous.revision == value.revision,
                      previous.variant == value.variant, previous.sources == value.sources,
                      transitions[previous.state]?.contains(value.state) == true,
                      previous.manifestHash == nil || previous.manifestHash == value.manifestHash,
                      previous.buildHash == nil || previous.buildHash == value.buildHash else {
                    throw SessionStoreError.invalid("Local build changed or has an invalid transition. Reopen it; no execution was retried.")
                }
            }
            var saved = value; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            let stmt = try statement(db, value.revision == 0
                ? "INSERT INTO ui_appearance_builds (payload,id,revision,variant_id) VALUES (?,?,?,?)"
                : "UPDATE ui_appearance_builds SET payload=?1,revision=?3 WHERE id=?2 AND revision=?5")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db); sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if value.revision == 0 { try bind(saved.variant.id.uuidString, to: stmt, at: 4, db: db) }
            else { sqlite3_bind_int64(stmt, 5, Int64(value.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            try Task.checkCancellation(); try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Independent additive records; session schema/payload and old jobs are unchanged.
extension RoundtableStore {
    public func projectWorks(_ profileID: String) throws -> [ProjectWork] {
        try ProjectMemory(profileID: profileID).validate()
        let db = try database(); defer { sqlite3_close(db) }
        guard try hasProjectWork(db) else { return [] }
        let stmt = try statement(db, "SELECT id, revision, payload, profile_id FROM project_work WHERE profile_id = ? LIMIT 33")
        defer { sqlite3_finalize(stmt) }; try bind(profileID, to: stmt, at: 1, db: db)
        var values: [ProjectWork] = []
        while true {
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { break }
            guard result == SQLITE_ROW else { throw failure(db) }
            let value = try decodeProjectWork(stmt)
            guard value.profileID == profileID, values.count < 32 else { throw SessionStoreError.invalid("Project work exceeds its supported local limit.") }
            values.append(value)
        }
        return values.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
    public func projectWork(_ id: UUID) throws -> ProjectWork? {
        let db = try database(); defer { sqlite3_close(db) }
        return try projectWork(id, db: db)
    }
    private func hasProjectWork(_ db: OpaquePointer) throws -> Bool {
        try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='project_work'") == 1
    }
    private func projectWork(_ id: UUID, db: OpaquePointer) throws -> ProjectWork? {
        guard try hasProjectWork(db) else { return nil }
        let stmt = try statement(db, "SELECT id, revision, payload, profile_id FROM project_work WHERE id = ?")
        defer { sqlite3_finalize(stmt) }; try bind(id.uuidString, to: stmt, at: 1, db: db)
        let result = sqlite3_step(stmt)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW else { throw failure(db) }
        return try decodeProjectWork(stmt)
    }
    private func decodeProjectWork(_ stmt: OpaquePointer) throws -> ProjectWork {
        guard let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 131_072 else {
            throw SessionStoreError.invalid("Saved project work is unreadable. Existing data was kept.")
        }
        let value = try JSONDecoder().decode(ProjectWork.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
        try value.validate()
        guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
              let profile = sqlite3_column_text(stmt, 3), String(cString: profile) == value.profileID,
              value.revision > 0, value.scopeVersion > 0, Int(sqlite3_column_int64(stmt, 1)) == value.revision else {
            throw SessionStoreError.invalid("Project work metadata does not match. Existing data was kept.")
        }
        return value
    }
    @discardableResult public func saveProjectWork(_ work: ProjectWork) async throws -> ProjectWork {
        try Task.checkCancellation()
        guard projectID == nil || (work.builds.isEmpty && work.assessments.isEmpty) else {throw SessionStoreError.invalid("BeanieKit appearance evidence belongs to Earlier workspace; project source/build linking is not available yet.")}
        try work.validate(allowCriteriaEdits: true)
        // Recheck newly attached builds, and all evidence on assessment confirmation.
        // No SQLite transaction spans an await. The subsequent transaction rechecks
        // the exact record and linked job metadata after actor reentrancy.
        let before = try projectWork(work.id)
        guard before?.revision == (work.revision == 0 ? nil : work.revision) else {
            throw SessionStoreError.invalid("Project work changed. Reopen it before saving; your edits remain here.")
        }
        let addingAssessment = work.assessments.count > (before?.assessments.count ?? 0)
        let checking = addingAssessment ? work.builds : work.builds.filter { !(before?.builds.contains($0) ?? false) }
        for build in checking { try await build.recheck(root: root) }
        try Task.checkCancellation()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS project_work (id TEXT PRIMARY KEY NOT NULL, profile_id TEXT NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            try Task.checkCancellation()
            let current = try projectWork(work.id, db: db)
            guard current == before else { throw SessionStoreError.invalid("Project work changed during checking. Reopen it; your edits remain here.") }
            var saved = work
            if let current {
                guard current.profileID == work.profileID, current.createdAt == work.createdAt, current.source == work.source,
                      current.scopeVersion == work.scopeVersion, work.assessments.starts(with: current.assessments),
                      work.assessments.count <= current.assessments.count + 1 else {
                    throw SessionStoreError.invalid("Saved provenance and owner review history cannot be rewritten.")
                }
                let changed = current.title != work.title || current.outcome != work.outcome || current.acceptance != work.acceptance || current.builds != work.builds
                if addingAssessment {
                    guard !changed, current.notes == work.notes, let assessment = work.assessments.last,
                          assessment.scopeVersion == current.scopeVersion, assessment.notes == current.notes else {
                        throw SessionStoreError.invalid("Owner review must match the whole saved work and its current scope. Save edits before reviewing.")
                    }
                }
                if changed {
                    guard !addingAssessment, saved.scopeVersion < Int.max - 1 else { throw SessionStoreError.invalid("Save changed criteria before reviewing them.") }
                    saved.scopeVersion += 1
                }
            } else {
                guard work.revision == 0, work.scopeVersion == 0, work.assessments.isEmpty,
                      try scalar(db, "SELECT count(*) FROM project_work") < 128 else { throw SessionStoreError.invalid("Work record limit reached, or invalid new work. Existing records were kept.") }
                let count = try statement(db, "SELECT count(*) FROM project_work WHERE profile_id = ?")
                defer { sqlite3_finalize(count) }; try bind(work.profileID, to: count, at: 1, db: db)
                guard sqlite3_step(count) == SQLITE_ROW, sqlite3_column_int(count, 0) < 32 else { throw SessionStoreError.invalid("Thirty-two work records reached for this project. No records were removed.") }
                if let source = work.source {
                    let stmt = try statement(db, "SELECT id, revision, payload FROM sessions WHERE id = ?")
                    defer { sqlite3_finalize(stmt) }; try bind(source.sessionID.uuidString, to: stmt, at: 1, db: db)
                    guard sqlite3_step(stmt) == SQLITE_ROW else { throw SessionStoreError.invalid("Source decision unavailable. Review a saved decision again.") }
                    let session = try decode(stmt)
                    guard try ProjectDecisionReference(session: session, decisionID: source.decision.id) == source else {
                        throw SessionStoreError.invalid("Source session changed. Review its saved decision again; your work draft remains here.")
                    }
                }
                saved.scopeVersion = 1
            }
            for build in checking {
                let stmt = try statement(db, "SELECT id, revision, payload FROM ui_worker_jobs WHERE id = ?")
                defer { sqlite3_finalize(stmt) }; try bind(build.id.uuidString, to: stmt, at: 1, db: db)
                guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 131_072 else {
                    throw SessionStoreError.invalid("Linked appearance build is unavailable. No work changes were saved.")
                }
                let job = try JSONDecoder().decode(UIWorkerJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
                try job.validate()
                guard build.matches(job), Int(sqlite3_column_int64(stmt, 1)) == job.revision else { throw SessionStoreError.invalid("Linked build record changed. Recheck it before saving.") }
            }
            saved.revision += 1; saved.updatedAt = Date(); try saved.validate()
            let data = try JSONEncoder().encode(saved)
            let stmt = try statement(db, work.revision == 0
                ? "INSERT INTO project_work (payload, id, profile_id, revision) VALUES (?, ?, ?, ?)"
                : "UPDATE project_work SET payload = ?, revision = ?4 WHERE id = ?2 AND profile_id = ?3 AND revision = ?5")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db); try bind(saved.profileID, to: stmt, at: 3, db: db)
            sqlite3_bind_int64(stmt, 4, Int64(saved.revision))
            if work.revision != 0 { sqlite3_bind_int64(stmt, 5, Int64(work.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            try Task.checkCancellation()
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    public func projectMemory(_ profileID: String) throws -> ProjectMemory? {
        try ProjectMemory(profileID: profileID).validate()
        let db = try database(); defer { sqlite3_close(db) }
        return try projectMemory(profileID, db: db)
    }
    private func projectMemory(_ profileID: String, db: OpaquePointer) throws -> ProjectMemory? {
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='project_memory'") == 1 else { return nil }
        let stmt = try statement(db, "SELECT profile_id, revision, payload FROM project_memory WHERE profile_id = ?")
        defer { sqlite3_finalize(stmt) }; try bind(profileID, to: stmt, at: 1, db: db)
        let result = sqlite3_step(stmt)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 65_536 else { throw failure(db) }
        let memory = try JSONDecoder().decode(ProjectMemory.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
        try memory.validate()
        guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == memory.profileID,
              memory.profileID == profileID, memory.revision > 0,
              Int(sqlite3_column_int64(stmt, 1)) == memory.revision else {
            throw SessionStoreError.invalid("Project memory metadata does not match. Existing data was kept.")
        }
        return memory
    }
    @discardableResult public func saveProjectMemory(_ memory: ProjectMemory) throws -> ProjectMemory {
        try memory.validate()
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            try execute(db, "CREATE TABLE IF NOT EXISTS project_memory (profile_id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            if memory.revision == 0, try scalar(db, "SELECT count(*) FROM project_memory") >= 32 {
                throw SessionStoreError.invalid("Thirty-two project memories reached. No records were removed.")
            }
            var saved = memory; saved.revision += 1; saved.updatedAt = Date(); try saved.validate()
            let data = try JSONEncoder().encode(saved)
            let stmt = try statement(db, memory.revision == 0
                ? "INSERT INTO project_memory (payload, profile_id, revision) VALUES (?, ?, ?)"
                : "UPDATE project_memory SET payload = ?, revision = ?3 WHERE profile_id = ?2 AND revision = ?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let code = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }
            guard code == SQLITE_OK else { throw failure(db) }
            try bind(saved.profileID, to: stmt, at: 2, db: db); sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if memory.revision != 0 { sqlite3_bind_int64(stmt, 4, Int64(memory.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            guard sqlite3_changes(db) == 1 else { throw SessionStoreError.invalid("Project memory changed in another window. Reopen it before saving; your edits remain here.") }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Immutable selected-source origins. Older session payloads stay at version7.
extension RoundtableStore {
    private func sourceContextFormat(_ db: OpaquePointer, create: Bool) throws -> Bool {
        let hasFormat = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='project_source_format'") == 1
        let hasRows = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='project_source_contexts'") == 1
        if !hasFormat && !hasRows {
            guard create else { return false }
            try execute(db, "CREATE TABLE project_source_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL)")
            try execute(db, "INSERT INTO project_source_format VALUES (1,1)")
            try execute(db, "CREATE TABLE project_source_contexts (child_id TEXT PRIMARY KEY NOT NULL,work_id TEXT NOT NULL,payload BLOB NOT NULL)")
            return true
        }
        guard hasFormat, hasRows, try scalar(db, "SELECT count(*) FROM project_source_format") == 1,
              try scalar(db, "SELECT version FROM project_source_format WHERE id=1") == 1 else {
            throw SessionStoreError.invalid("Selected-source history needs a compatible format. Existing sessions were kept.")
        }
        return true
    }
    public func sourceContext(for id: UUID) throws -> ProjectSourceContext? {
        let db = try database(); defer { sqlite3_close(db) }
        guard try sourceContextFormat(db, create: false) else { return nil }
        let stmt = try statement(db, "SELECT child_id,work_id,payload FROM project_source_contexts WHERE child_id=?")
        defer { sqlite3_finalize(stmt) }; try bind(id.uuidString, to: stmt, at: 1, db: db)
        let code = sqlite3_step(stmt); if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 24_576 else {
            throw SessionStoreError.invalid("Selected-source origin is unreadable. Session text was kept.")
        }
        let value = try JSONDecoder().decode(ProjectSourceContext.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
        try value.validate()
        guard let child = sqlite3_column_text(stmt, 0), String(cString: child) == value.id.uuidString,
              let work = sqlite3_column_text(stmt, 1), String(cString: work) == value.work.id.uuidString else {
            throw SessionStoreError.invalid("Selected-source origin metadata changed. Session text was kept.")
        }
        return value
    }
    private func insertSourceContext(_ origin: ProjectSourceContext, db: OpaquePointer) throws {
        _ = try sourceContextFormat(db, create: true)
        guard try scalar(db, "SELECT count(*) FROM project_source_contexts") < 128 else {
            throw SessionStoreError.invalid("This workspace has 128 selected-source reviews. Existing records were kept.")
        }
        let bytes = try JSONEncoder().encode(origin)
        let stmt = try statement(db, "INSERT INTO project_source_contexts (child_id,work_id,payload) VALUES (?,?,?)")
        defer { sqlite3_finalize(stmt) }; try bind(origin.id.uuidString, to: stmt, at: 1, db: db); try bind(origin.work.id.uuidString, to: stmt, at: 2, db: db)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard bytes.withUnsafeBytes({sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient)}) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
    }
}

// Full selected source snapshots are opt-in local evidence, never approval.
extension RoundtableStore {
    public func sourcePatchJobs() throws -> [SourcePatchJob] {
        let db = try database(); defer { sqlite3_close(db) }
        return try sourcePatchJobs(db: db)
    }
    private func sourcePatchJobs(db: OpaquePointer) throws -> [SourcePatchJob] {
        let tables = try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('source_patch_jobs','source_patch_format')")
        if tables == 0 { return [] }
        guard tables == 2, try scalar(db, "SELECT count(*) FROM source_patch_format") == 1,
              try scalar(db, "SELECT version FROM source_patch_format WHERE id=1") == 1 else {
            throw SessionStoreError.invalid("Source patch history needs a compatible format. Existing records were kept.")
        }
        let stmt = try statement(db, "SELECT id,revision,payload FROM source_patch_jobs LIMIT 21"); defer { sqlite3_finalize(stmt) }
        var values: [SourcePatchJob] = []
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 131_072 else { throw failure(db) }
            let value = try JSONDecoder().decode(SourcePatchJob.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2))))
            try value.validate()
            guard let id = sqlite3_column_text(stmt, 0), String(cString: id) == value.id.uuidString,
                  Int(sqlite3_column_int64(stmt, 1)) == value.revision else { throw SessionStoreError.invalid("Source worker metadata mismatch.") }
            values.append(value)
        }
        guard values.count <= 20 else { throw SessionStoreError.invalid("Twenty source workers reached; history was kept.") }
        return values.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
    /// Intentionally permits a cancelled caller to checkpoint its terminal result.
    @discardableResult public func saveSourcePatchJob(_ job: SourcePatchJob) throws -> SourcePatchJob {
        try job.validate()
        let db = try database(); defer { sqlite3_close(db) }; try execute(db, "BEGIN IMMEDIATE")
        do {
            let existing = try sourcePatchJobs(db: db)
            if let old = existing.first(where: { $0.id == job.id }) {
                guard old.revision == job.revision, old.brief == job.brief, old.model == job.model, old.kind == job.kind, old.base == job.base else {
                    throw SessionStoreError.invalid("The source job changed. No record was replaced.")
                }
                let allowed: [String: Set<String>] = ["generating": ["awaitingReview","failed","cancelled","interrupted"], "awaitingReview": ["staging"], "staging": ["staged","failed","cancelled","interrupted"]]
                guard allowed[old.state]?.contains(job.state) == true,
                      old.state == "generating" || (old.response == job.response && old.tokens == job.tokens && old.reportedModel == job.reportedModel) else {
                    throw SessionStoreError.invalid("Source worker history cannot be rewritten or resumed.")
                }
            } else {
                guard job.revision == 0, job.state == "generating", job.response.isEmpty, job.tokens == nil, job.reportedModel == nil, job.manifestHash == nil, existing.count < 20 else {
                    throw SessionStoreError.invalid("Start a new source worker; saved results grant no authority.")
                }
            }
            if try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='source_patch_format'") == 0 {
                try execute(db, "CREATE TABLE source_patch_format (id INTEGER PRIMARY KEY CHECK(id=1), version INTEGER NOT NULL)")
                try execute(db, "INSERT INTO source_patch_format VALUES (1,1)")
                try execute(db, "CREATE TABLE source_patch_jobs (id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            }
            var saved = job; saved.revision += 1; saved.updatedAt = Date()
            let data = try JSONEncoder().encode(saved)
            guard data.count <= 131_072 else { throw SessionStoreError.invalid("Source worker record is too large.") }
            let stmt = try statement(db, job.revision == 0 ? "INSERT INTO source_patch_jobs (payload,id,revision) VALUES (?,?,?)" : "UPDATE source_patch_jobs SET payload=?,revision=?3 WHERE id=?2 AND revision=?4")
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard data.withUnsafeBytes({ sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString, to: stmt, at: 2, db: db); sqlite3_bind_int64(stmt, 3, Int64(saved.revision))
            if job.revision > 0 { sqlite3_bind_int64(stmt, 4, Int64(job.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            try execute(db, "COMMIT"); return saved
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }
}

// Compilation evidence is separate from source proposals and grants no run permission.
extension RoundtableStore {
    public func sourcePreviewBuilds() throws -> [SourcePreviewBuild] {
        let db = try database(); defer { sqlite3_close(db) }; return try sourcePreviewBuilds(db:db)
    }
    private func sourcePreviewBuilds(db: OpaquePointer) throws -> [SourcePreviewBuild] {
        let tables = try scalar(db,"SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('source_preview_builds','source_preview_format')")
        if tables == 0 { return [] }
        guard tables == 2, try scalar(db,"SELECT count(*) FROM source_preview_format") == 1, try scalar(db,"SELECT version FROM source_preview_format WHERE id=1") == 1 else { throw SessionStoreError.invalid("Source builds need a compatible format. Existing evidence was kept.") }
        let stmt = try statement(db,"SELECT id,source_id,revision,payload FROM source_preview_builds LIMIT 65"); defer { sqlite3_finalize(stmt) }
        var values: [SourcePreviewBuild] = []
        while true {
            let code = sqlite3_step(stmt); if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt,3), sqlite3_column_bytes(stmt,3) <= 131_072 else { throw failure(db) }
            let value = try JSONDecoder().decode(SourcePreviewBuild.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,3)))); try value.validate()
            guard let id = sqlite3_column_text(stmt,0), let source = sqlite3_column_text(stmt,1), String(cString:id) == value.id.uuidString, String(cString:source) == value.source.id.uuidString, Int(sqlite3_column_int64(stmt,2)) == value.revision else { throw SessionStoreError.invalid("Source build metadata mismatch.") }
            values.append(value)
        }
        guard values.count <= 64 else { throw SessionStoreError.invalid("Source build history limit exceeded. Nothing was removed.") }
        return values.sorted { $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt }
    }
    /// Terminal cancellation/failure checkpoints must survive a cancelled task.
    @discardableResult public func saveSourcePreviewBuild(_ attempt: SourcePreviewBuild) throws -> SourcePreviewBuild {
        try attempt.validate()
        let db = try database(); defer { sqlite3_close(db) }; try execute(db,"BEGIN IMMEDIATE")
        do {
            let existing = try sourcePreviewBuilds(db:db)
            if let old = existing.first(where: { $0.id == attempt.id }) {
                guard old.revision == attempt.revision, old.source == attempt.source, old.viewType == attempt.viewType, old.sources == attempt.sources, old.harnessHash == attempt.harnessHash,
                      old.state == "building", ["built","failed","cancelled","interrupted"].contains(attempt.state) else { throw SessionStoreError.invalid("Source build changed or cannot resume. Nothing was overwritten.") }
            } else {
                guard attempt.revision == 0, attempt.state == "building", attempt.buildHash == nil, existing.count < 64, existing.filter({ $0.source.id == attempt.source.id }).count < 4,
                      try sourcePatchJobs(db:db).contains(attempt.source) else { throw SessionStoreError.invalid("Save a current source patch or start a new permitted attempt. Four builds per source,64 per workspace; existing work is retained.") }
            }
            if try scalar(db,"SELECT count(*) FROM sqlite_master WHERE type='table' AND name='source_preview_format'") == 0 {
                try execute(db,"CREATE TABLE source_preview_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL)"); try execute(db,"INSERT INTO source_preview_format VALUES (1,1)")
                try execute(db,"CREATE TABLE source_preview_builds (id TEXT PRIMARY KEY NOT NULL,source_id TEXT NOT NULL,revision INTEGER NOT NULL,payload BLOB NOT NULL)")
            }
            var saved = attempt; saved.revision += 1; saved.updatedAt = Date(); let data = try JSONEncoder().encode(saved)
            guard data.count <= 131_072 else { throw SessionStoreError.invalid("Source build record is too large.") }
            let stmt = try statement(db,attempt.revision == 0 ? "INSERT INTO source_preview_builds (payload,id,revision,source_id) VALUES (?,?,?,?)" : "UPDATE source_preview_builds SET payload=?,revision=?3 WHERE id=?2 AND revision=?4"); defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            guard data.withUnsafeBytes({ sqlite3_bind_blob(stmt,1,$0.baseAddress,Int32($0.count),transient) }) == SQLITE_OK else { throw failure(db) }
            try bind(saved.id.uuidString,to:stmt,at:2,db:db); sqlite3_bind_int64(stmt,3,Int64(saved.revision))
            if attempt.revision == 0 { try bind(saved.source.id.uuidString,to:stmt,at:4,db:db) } else { sqlite3_bind_int64(stmt,4,Int64(attempt.revision)) }
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw failure(db) }
            try execute(db,"COMMIT"); return saved
        } catch { try? execute(db,"ROLLBACK"); throw error }
    }
}

// The registry lives only in the retained engine-level database. Project history
// lives in separately identity-bound databases, never in the selected folder.
extension RoundtableStore {
    public func projectCatalog() throws -> WorkspaceProjectCatalog {
        guard projectID == nil else {throw SessionStoreError.invalid("Project registry requires the app workspace.")}
        let db=try database();defer {sqlite3_close(db)}
        return try projectCatalog(db)
    }
    private func projectCatalog(_ db: OpaquePointer) throws -> WorkspaceProjectCatalog {
        guard try scalar(db,"SELECT count(*) FROM sqlite_master WHERE type='table' AND name='workspace_projects'")==1 else {return WorkspaceProjectCatalog()}
        let stmt=try statement(db,"SELECT revision,payload FROM workspace_projects WHERE id=1");defer {sqlite3_finalize(stmt)}
        guard sqlite3_step(stmt)==SQLITE_ROW,let bytes=sqlite3_column_blob(stmt,1),sqlite3_column_bytes(stmt,1)<=262144,
              try scalar(db,"SELECT count(*) FROM workspace_projects")==1 else {throw SessionStoreError.invalid("Project registry is unreadable. Existing projects were kept.")}
        let value=try JSONDecoder().decode(WorkspaceProjectCatalog.self,from:Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,1))))
        try value.validate()
        guard value.revision>0,Int(sqlite3_column_int64(stmt,0))==value.revision else {throw SessionStoreError.invalid("Project registry metadata changed. Reload before switching.")}
        return value
    }
    @discardableResult public func saveProjectCatalog(_ value: WorkspaceProjectCatalog) throws -> WorkspaceProjectCatalog {
        try Task.checkCancellation();try value.validate()
        guard projectID == nil else {throw SessionStoreError.invalid("Project registry requires the app workspace.")}
        let db=try database();defer {sqlite3_close(db)}
        try execute(db,"BEGIN IMMEDIATE")
        do {
            let current=try projectCatalog(db)
            guard current.revision==value.revision, value.projects.count>=current.projects.count,
                  Array(value.projects.prefix(current.projects.count))==current.projects else {throw SessionStoreError.invalid("Projects changed in another window. Reload before switching; no project was changed.")}
            try execute(db,"CREATE TABLE IF NOT EXISTS workspace_projects (id INTEGER PRIMARY KEY CHECK(id=1),revision INTEGER NOT NULL,payload BLOB NOT NULL)")
            var saved=value;saved.revision+=1;try saved.validate()
            let data=try JSONEncoder().encode(saved);guard data.count<=262144 else {throw SessionStoreError.invalid("Project registry exceeds its local limit.")}
            let stmt=try statement(db,current.revision==0 ? "INSERT INTO workspace_projects VALUES (1,?,?)" : "UPDATE workspace_projects SET revision=?,payload=? WHERE id=1 AND revision=?")
            defer {sqlite3_finalize(stmt)}
            sqlite3_bind_int64(stmt,1,Int64(saved.revision))
            let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
            guard data.withUnsafeBytes({sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK else {throw failure(db)}
            if current.revision>0 {sqlite3_bind_int64(stmt,3,Int64(current.revision))}
            guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else {throw failure(db)}
            try Task.checkCancellation();try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
}

// Multi-file task evidence is additive; old source/appearance formats stay intact.
extension RoundtableStore {
    private func workTables(_ db:OpaquePointer,create:Bool=false) throws -> Bool {
        let count=try scalar(db,"SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('work_records','work_record_format')")
        if count==0 {
            if !create {return false}
            try execute(db,"CREATE TABLE work_record_format (id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL)")
            try execute(db,"INSERT INTO work_record_format VALUES (1,1)")
            try execute(db,"CREATE TABLE work_records (kind TEXT NOT NULL,id TEXT NOT NULL,revision INTEGER NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(kind,id))")
        } else {guard count==2,try scalar(db,"SELECT count(*) FROM work_record_format")==1,try scalar(db,"SELECT version FROM work_record_format WHERE id=1")==1 else {throw SessionStoreError.invalid("Task evidence needs a compatible format. Existing records kept.")}}
        return true
    }
    private func workRows<T:WorkStoredRecord>(_ db:OpaquePointer,_ kind:String,_ type:T.Type,cap:Int) throws -> [T] {
        guard try workTables(db) else {return []}
        let stmt=try statement(db,"SELECT id,revision,payload FROM work_records WHERE kind=? LIMIT ?");defer {sqlite3_finalize(stmt)}
        try bind(kind,to:stmt,at:1,db:db);sqlite3_bind_int64(stmt,2,Int64(cap+1));var result:[T]=[]
        while true {
            let code=sqlite3_step(stmt);if code==SQLITE_DONE {break}
            guard code==SQLITE_ROW,let raw=sqlite3_column_blob(stmt,2),(1...131072).contains(Int(sqlite3_column_bytes(stmt,2))) else {throw failure(db)}
            let value=try JSONDecoder().decode(T.self,from:Data(bytes:raw,count:Int(sqlite3_column_bytes(stmt,2))));try value.validate()
            guard let id=sqlite3_column_text(stmt,0),String(cString:id)==value.id.uuidString,Int(sqlite3_column_int64(stmt,1))==value.revision,value.revision>0,value.projectID==projectID else {throw SessionStoreError.invalid("Task evidence identity differs from this project.")}
            result.append(value)
        }
        guard result.count<=cap else {throw SessionStoreError.invalid("Task evidence history limit reached. Nothing was removed.")};return result
    }
    private func writeWorkRecord<T:WorkStoredRecord>(_ db:OpaquePointer,_ kind:String,_ value:T) throws -> T {
        _ = try workTables(db,create:true)
        var saved=value;saved.revision+=1;try saved.validate();let data=try JSONEncoder().encode(saved)
        guard data.count<=131072 else {throw SessionStoreError.invalid("Task evidence exceeds its local bound.")}
        let stmt=try statement(db,value.revision==0 ? "INSERT INTO work_records VALUES (?,?,?,?)" : "UPDATE work_records SET revision=?3,payload=?4 WHERE kind=?1 AND id=?2 AND revision=?5");defer {sqlite3_finalize(stmt)}
        try bind(kind,to:stmt,at:1,db:db);try bind(saved.id.uuidString,to:stmt,at:2,db:db);sqlite3_bind_int64(stmt,3,Int64(saved.revision))
        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
        guard data.withUnsafeBytes({sqlite3_bind_blob(stmt,4,$0.baseAddress,Int32($0.count),transient)})==SQLITE_OK else {throw failure(db)}
        if value.revision>0 {sqlite3_bind_int64(stmt,5,Int64(value.revision))}
        guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else {throw failure(db)};return saved
    }
    public func workCapabilities() throws -> WorkCapabilities {
        guard let projectID else {throw SessionStoreError.invalid("Select a named project before configuring Work.")}
        let db=try database();defer {sqlite3_close(db)}
        return try workRows(db,"capabilities",WorkCapabilities.self,cap:1).first ?? WorkCapabilities(projectID:projectID)
    }
    public func saveWorkCapabilities(_ value:WorkCapabilities) throws -> WorkCapabilities {
        try value.validate();try Task.checkCancellation();guard value.projectID==projectID else {throw SessionStoreError.invalid("Capabilities belong to a different project.")}
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN IMMEDIATE")
        do {
            let old=try workRows(db,"capabilities",WorkCapabilities.self,cap:1).first
            guard old?.revision ?? 0 == value.revision else {throw SessionStoreError.invalid("Skills/behavior changed. Reload before saving.")}
            let saved=try writeWorkRecord(db,"capabilities",value);try Task.checkCancellation();try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
    public func workAttempts() throws -> [WorkAttempt] {
        let db=try database();defer {sqlite3_close(db)};return try workRows(db,"attempt",WorkAttempt.self,cap:64).sorted {$0.updatedAt>$1.updatedAt}
    }
    public func workChecks() throws -> [WorkCheck] {
        let db=try database();defer {sqlite3_close(db)};return try workRows(db,"check",WorkCheck.self,cap:128).sorted {$0.updatedAt>$1.updatedAt}
    }
    /// Cancelled execution may checkpoint terminal evidence. This never dispatches work.
    public func saveWorkAttempt(_ value:WorkAttempt) throws -> WorkAttempt {
        try value.validate();guard value.projectID==projectID else {throw SessionStoreError.invalid("Task belongs to a different project.")}
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN IMMEDIATE")
        do {
            let rows=try workRows(db,"attempt",WorkAttempt.self,cap:64)
            if let old=rows.first(where:{$0.id==value.id}) {
                if old.revision==value.revision+1,["proposed","staged","failed","cancelled","interrupted"].contains(value.state) {
                    var same=old;same.revision=value.revision
                    if same==value {try execute(db,"COMMIT");return old}
                }
                if value.state=="staging" {guard let task=try projectWork(value.task.id,db:db),try ProjectSourceWork(task)==value.task else {throw SessionStoreError.invalid("Task changed before staging dispatch.")}}
                let allowed:[String:Set<String>]=["generating":["proposed","failed","cancelled","interrupted"],"proposed":["staging"],"staging":["staged","failed","cancelled","interrupted"]]
                guard old.revision==value.revision,old.projectID==value.projectID,old.task==value.task,old.files==value.files,old.skills==value.skills,old.behavior==value.behavior,old.model==value.model,old.capabilitiesRevision==value.capabilitiesRevision,
                      allowed[old.state]?.contains(value.state)==true,old.state=="generating" || (old.response==value.response && old.tokens==value.tokens && old.reportedModel==value.reportedModel) else {throw SessionStoreError.invalid("Task attempt changed or cannot resume.")}
            } else {
                guard rows.count<64,value.revision==0,value.state=="generating",value.response.isEmpty,value.tokens==nil,value.reportedModel==nil,value.manifestHash==nil,
                      let work=try projectWork(value.task.id,db:db),try ProjectSourceWork(work)==value.task else {throw SessionStoreError.invalid("Save the current task before a new attempt.")}
                let caps=try workRows(db,"capabilities",WorkCapabilities.self,cap:1).first
                guard let caps,caps.revision==value.capabilitiesRevision,caps.behavior==value.behavior,value.skills.allSatisfy({caps.skills.contains($0)}) else {throw SessionStoreError.invalid("Reviewed skill/behavior settings changed.")}
            }
            let saved=try writeWorkRecord(db,"attempt",value);try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
    public func saveWorkCheck(_ value:WorkCheck) throws -> WorkCheck {
        try value.validate();guard value.projectID==projectID else {throw SessionStoreError.invalid("Build belongs to a different project.")}
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN IMMEDIATE")
        do {
            let rows=try workRows(db,"check",WorkCheck.self,cap:128)
            if let old=rows.first(where:{$0.id==value.id}) {
                if old.revision==value.revision+1,["built","reviewed","failed","cancelled","interrupted"].contains(value.state) {
                    var same=old;same.revision=value.revision
                    if same==value {try execute(db,"COMMIT");return old}
                }
                guard old.revision==value.revision,old.state=="checking",["built","reviewed","failed","cancelled","interrupted"].contains(value.state),old.projectID==value.projectID,old.attemptID==value.attemptID,old.attemptRevision==value.attemptRevision,old.taskID==value.taskID,old.scopeVersion==value.scopeVersion,old.manifestHash==value.manifestHash,old.plugin==value.plugin,old.sources==value.sources else {throw SessionStoreError.invalid("Saved build cannot be rewritten or resumed.")}
            } else {
                let attempts=try workRows(db,"attempt",WorkAttempt.self,cap:64)
                guard rows.count<128,rows.filter({$0.attemptID==value.attemptID}).count<8,value.revision==0,value.state=="checking",value.receiptHash==nil,
                      let attempt=attempts.first(where:{$0.id==value.attemptID}),attempt.state=="staged",attempt.revision==value.attemptRevision,attempt.manifestHash==value.manifestHash,attempt.task.id==value.taskID,attempt.task.scopeVersion==value.scopeVersion,
                      let work=try projectWork(value.taskID,db:db),try ProjectSourceWork(work)==attempt.task,
                      let caps=try workRows(db,"capabilities",WorkCapabilities.self,cap:1).first,caps.plugins.contains(value.plugin) else {throw SessionStoreError.invalid("Select current task evidence and enable its local check plugin. Eight checks per attempt.")}
            }
            let saved=try writeWorkRecord(db,"check",value);try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
}

// Apply/rollback authority is never stored. These rows retain only exact evidence.
extension RoundtableStore {
    private func resultSnapshot(_ id:UUID, db:OpaquePointer) throws -> WorkResultSnapshot {
        guard let attempt=try workRows(db,"attempt",WorkAttempt.self,cap:64).first(where:{$0.id==id}),
              let work=try projectWork(attempt.task.id,db:db),try ProjectSourceWork(work)==attempt.task else {
            throw SessionStoreError.invalid("Task criteria or revision changed. Review a current saved candidate; earlier reviews remain historical.")
        }
        return try WorkResultSnapshot.capture(attempt,checks:workRows(db,"check",WorkCheck.self,cap:128),mutations:workRows(db,"mutation",WorkMutation.self,cap:128))
    }
    /// One consistent saved-record snapshot. Does not open project files or run tools.
    public func workResultSnapshot(_ attemptID:UUID) throws -> WorkResultSnapshot {
        try Task.checkCancellation()
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN")
        do {let value=try resultSnapshot(attemptID,db:db);try Task.checkCancellation();try execute(db,"COMMIT");return value}
        catch {try? execute(db,"ROLLBACK");throw error}
    }
    public func workResults() throws -> [WorkResultAssessment] {
        let db=try database();defer {sqlite3_close(db)}
        return try workRows(db,"result-review",WorkResultAssessment.self,cap:128).sorted {
            $0.recordedAt == $1.recordedAt ? $0.id.uuidString < $1.id.uuidString : $0.recordedAt > $1.recordedAt
        }
    }
    public func saveWorkResult(_ value:WorkResultAssessment) throws -> WorkResultAssessment {
        try value.validate();try Task.checkCancellation()
        guard value.projectID==projectID else {throw SessionStoreError.invalid("Result review belongs to another project.")}
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN IMMEDIATE")
        do {
            let rows=try workRows(db,"result-review",WorkResultAssessment.self,cap:128)
            // Reconcile an exact committed request before checking source freshness.
            // A lost acknowledgement must not duplicate or rewrite owner feedback.
            if let old=rows.first(where:{$0.id==value.id}) {
                var normalized=old;normalized.revision=value.revision
                guard normalized==value else {throw SessionStoreError.invalid("Saved owner reviews are immutable. Record a new review for a revised verdict.")}
                try execute(db,"COMMIT");return old
            }
            guard value.revision==0,rows.count<128,rows.filter({$0.snapshot.attemptID==value.snapshot.attemptID}).count<16,
                  try resultSnapshot(value.snapshot.attemptID,db:db)==value.snapshot else {
                throw SessionStoreError.invalid("Saved task/check/apply evidence changed, or review limit reached. Cancel and review again; existing records were kept.")
            }
            let saved=try writeWorkRecord(db,"result-review",value);try Task.checkCancellation();try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
    public func workMutations() throws -> [WorkMutation] {
        let db=try database();defer {sqlite3_close(db)}
        return try workRows(db,"mutation",WorkMutation.self,cap:128).sorted {$0.updatedAt>$1.updatedAt}
    }
    public func saveWorkMutation(_ value:WorkMutation) throws -> WorkMutation {
        try value.validate();guard value.projectID==projectID else {throw SessionStoreError.invalid("Project change belongs to another project.")}
        let db=try database();defer {sqlite3_close(db)};try execute(db,"BEGIN IMMEDIATE")
        do {
            let rows=try workRows(db,"mutation",WorkMutation.self,cap:128)
            if let old=rows.first(where:{$0.id==value.id}) {
                if old.revision==value.revision+1 {var same=old;same.revision=value.revision;if same==value {try execute(db,"COMMIT");return old}}
                let allowed:[String:Set<String>]=["preparing":["mutating","failed","cancelled","interrupted"],"mutating":["applied","rolledBack","failed","cancelled","interrupted"]]
                // An uncertain dispatch-checkpoint commit may already exist one
                // revision ahead. Persist only a stopped outcome; never resume it.
                if value.state=="failed",value.completed.isEmpty,value.receiptHash==nil,old.revision==value.revision+1,old.plan==value.plan,["preparing","mutating"].contains(old.state),old.preparedHash==nil || old.preparedHash==value.preparedHash {
                    var stopped=value;stopped.revision=old.revision
                    let saved=try writeWorkRecord(db,"mutation",stopped);try execute(db,"COMMIT");return saved
                }
                guard old.revision==value.revision,old.plan==value.plan,allowed[old.state]?.contains(value.state)==true,
                      old.preparedHash==nil || old.preparedHash==value.preparedHash else {throw SessionStoreError.invalid("Saved apply/rollback evidence cannot be rewritten or resumed.")}
            } else {
                guard rows.count<128,value.revision==0,["preparing","failed"].contains(value.state),(value.state=="failed" || value.preparedHash==nil),value.receiptHash==nil,value.completed.isEmpty else {throw SessionStoreError.invalid("Invalid new project change or history limit reached.")}
                if value.plan.direction=="rollback" {
                    guard let app=rows.first(where:{$0.id==value.plan.applyID}),app.plan.direction=="apply",app.preparedHash != nil,app.plan.root==value.plan.root,app.plan.attemptID==value.plan.attemptID,app.plan.attemptRevision==value.plan.attemptRevision,app.plan.manifestHash==value.plan.manifestHash,app.plan.taskID==value.plan.taskID,app.plan.taskRevision==value.plan.taskRevision,app.plan.scopeVersion==value.plan.scopeVersion,
                          rows.filter({$0.plan.applyID==app.id}).count<8,value.plan.targets.count==app.plan.targets.count,
                          value.plan.targets.allSatisfy({slot in app.plan.targets.contains(where:{$0.id==slot.id && $0.path==slot.path && $0.baseHash==slot.baseHash && $0.candidateHash==slot.candidateHash && $0.parent==slot.parent})}),
                          value.plan.related==rows.filter({$0.plan.applyID==app.id && $0.preparedHash != nil}).map({WorkJournalReference(id:$0.id,hash:$0.preparedHash!)}).sorted(by:{$0.id.uuidString<$1.id.uuidString}) else {throw SessionStoreError.invalid("Rollback must match saved application and its exact recovery history. Eight rollback reviews per application.")}
                } else {
                    guard rows.filter({$0.plan.direction=="apply" && $0.plan.attemptID==value.plan.attemptID}).count<4 else {throw SessionStoreError.invalid("Four apply attempts reached for this candidate. Existing backups are retained.")}
                }
            }
            if value.plan.direction=="apply" {
                guard let attempt=try workRows(db,"attempt",WorkAttempt.self,cap:64).first(where:{$0.id==value.plan.attemptID}),attempt.state=="staged",attempt.revision==value.plan.attemptRevision,attempt.manifestHash==value.plan.manifestHash,attempt.task.id==value.plan.taskID,attempt.task.revision==value.plan.taskRevision,attempt.task.scopeVersion==value.plan.scopeVersion else {throw SessionStoreError.invalid("The saved application source differs.")}
                if ["preparing","mutating"].contains(value.state) {
                    guard let task=try projectWork(attempt.task.id,db:db),try ProjectSourceWork(task)==attempt.task else {throw SessionStoreError.invalid("Save current task criteria and review its exact staged candidate before applying.")}
                }
                let candidates=try MultiFileProposal.decode(attempt.response,files:attempt.files).candidates
                let changed=attempt.files
                guard value.plan.targets.count==changed.count,value.plan.targets.allSatisfy({slot in changed.contains(where:{$0.id==slot.id && $0.path==slot.path && $0.hash==slot.baseHash && UIWorkerContract.hash(Data(candidates[$0.id]!.utf8))==slot.candidateHash && slot.operation==($0.isNew ? "create":candidates[$0.id] != $0.base ? "replace":"none") && ($0.isNew ? slot.before==nil:slot.before?.hash==$0.hash)})}) else {throw SessionStoreError.invalid("Apply scope differs from the complete saved change.")}
            }
            let saved=try writeWorkRecord(db,"mutation",value);try execute(db,"COMMIT");return saved
        } catch {try? execute(db,"ROLLBACK");throw error}
    }
}

// Opaque table-run side tables, created lazily like roundtable_followups. user_version stays 7 and the
// session payload is untouched; the engine owns the payload types and versions them itself.
extension RoundtableStore {
    public func saveTableRunPayload(runID: UUID, sessionID: UUID, payload: Data, expectedRevision: Int?) throws -> Int {
        guard !payload.isEmpty, payload.count <= 1_000_000 else {
            throw SessionStoreError.invalid("A table run record must be between 1 byte and 1 MB. Nothing was saved.")
        }
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let sessionStmt = try statement(db, "SELECT count(*) FROM sessions WHERE id = ?")
            defer { sqlite3_finalize(sessionStmt) }; try bind(sessionID.uuidString, to: sessionStmt, at: 1, db: db)
            guard sqlite3_step(sessionStmt) == SQLITE_ROW, sqlite3_column_int(sessionStmt, 0) == 1 else {
                throw SessionStoreError.invalid("Save the session before saving a table run.")
            }
            try execute(db, "CREATE TABLE IF NOT EXISTS roundtable_table_runs (run_id TEXT PRIMARY KEY NOT NULL, session_id TEXT NOT NULL, revision INTEGER NOT NULL, payload BLOB NOT NULL)")
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let revision: Int
            if let expectedRevision {
                guard expectedRevision >= 1, expectedRevision < Int.max else { throw SessionStoreError.invalid("Invalid table run revision.") }
                revision = expectedRevision + 1
                let stmt = try statement(db, "UPDATE roundtable_table_runs SET payload = ?, revision = ?3 WHERE run_id = ?2 AND session_id = ?5 AND revision = ?4")
                defer { sqlite3_finalize(stmt) }
                guard payload.withUnsafeBytes({ sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else { throw failure(db) }
                try bind(runID.uuidString, to: stmt, at: 2, db: db)
                sqlite3_bind_int64(stmt, 3, Int64(revision)); sqlite3_bind_int64(stmt, 4, Int64(expectedRevision))
                try bind(sessionID.uuidString, to: stmt, at: 5, db: db)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
                guard sqlite3_changes(db) == 1 else {
                    throw SessionStoreError.invalid("This table run changed elsewhere. Reload it before saving.")
                }
            } else {
                revision = 1
                let countStmt = try statement(db, "SELECT count(*) FROM roundtable_table_runs WHERE session_id = ?")
                defer { sqlite3_finalize(countStmt) }; try bind(sessionID.uuidString, to: countStmt, at: 1, db: db)
                guard sqlite3_step(countStmt) == SQLITE_ROW, sqlite3_column_int(countStmt, 0) < 50 else {
                    throw SessionStoreError.invalid("A session holds at most fifty table runs. Nothing was saved.")
                }
                let stmt = try statement(db, "INSERT INTO roundtable_table_runs (run_id, session_id, revision, payload) VALUES (?, ?, ?, ?)")
                defer { sqlite3_finalize(stmt) }
                try bind(runID.uuidString, to: stmt, at: 1, db: db); try bind(sessionID.uuidString, to: stmt, at: 2, db: db)
                sqlite3_bind_int64(stmt, 3, Int64(revision))
                guard payload.withUnsafeBytes({ sqlite3_bind_blob(stmt, 4, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK else { throw failure(db) }
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    if sqlite3_errcode(db) == SQLITE_CONSTRAINT { throw SessionStoreError.invalid("This table run already exists. Reload it before saving.") }
                    throw failure(db)
                }
            }
            try execute(db, "COMMIT")
            return revision
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    public func tableRunPayloads(sessionID: UUID) throws -> [(runID: UUID, revision: Int, payload: Data)] {
        let result = try tableRunPayloadsSkippingUnreadable(sessionID: sessionID)
        guard result.unreadable == 0 else { throw SessionStoreError.invalid("A table run record is unreadable. Session data was kept.") }
        return result.rows
    }

    /// Like `tableRunPayloads`, but a row that cannot be read (bad id, no payload, over 1 MB) is skipped and counted
    /// instead of failing the whole list. The row stays in the database untouched.
    public func tableRunPayloadsSkippingUnreadable(sessionID: UUID) throws -> (rows: [(runID: UUID, revision: Int, payload: Data)], unreadable: Int) {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='roundtable_table_runs'") == 1 else { return ([], 0) }
        let stmt = try statement(db, "SELECT run_id, revision, payload FROM roundtable_table_runs WHERE session_id = ? ORDER BY rowid")
        defer { sqlite3_finalize(stmt) }; try bind(sessionID.uuidString, to: stmt, at: 1, db: db)
        var values: [(runID: UUID, revision: Int, payload: Data)] = []
        var unreadable = 0
        while true {
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else { throw failure(db) }
            guard let id = sqlite3_column_text(stmt, 0), let runID = UUID(uuidString: String(cString: id)),
                  let bytes = sqlite3_column_blob(stmt, 2), sqlite3_column_bytes(stmt, 2) <= 1_000_000 else {
                unreadable += 1; continue
            }
            values.append((runID, Int(sqlite3_column_int64(stmt, 1)), Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 2)))))
        }
        return (values, unreadable)
    }

    public func saveTableSetupPayload(sessionID: UUID, payload: Data) throws {
        guard !payload.isEmpty, payload.count <= 200_000 else {
            throw SessionStoreError.invalid("A table setup must be between 1 byte and 200 KB. Nothing was saved.")
        }
        let db = try database(); defer { sqlite3_close(db) }
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let sessionStmt = try statement(db, "SELECT count(*) FROM sessions WHERE id = ?")
            defer { sqlite3_finalize(sessionStmt) }; try bind(sessionID.uuidString, to: sessionStmt, at: 1, db: db)
            guard sqlite3_step(sessionStmt) == SQLITE_ROW, sqlite3_column_int(sessionStmt, 0) == 1 else {
                throw SessionStoreError.invalid("Save the session before saving its table setup.")
            }
            try execute(db, "CREATE TABLE IF NOT EXISTS roundtable_table_setups (session_id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
            let stmt = try statement(db, "INSERT OR REPLACE INTO roundtable_table_setups (session_id, payload) VALUES (?, ?)")
            defer { sqlite3_finalize(stmt) }
            try bind(sessionID.uuidString, to: stmt, at: 1, db: db)
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard payload.withUnsafeBytes({ sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient) }) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            try execute(db, "COMMIT")
        } catch { try? execute(db, "ROLLBACK"); throw error }
    }

    public func tableSetupPayload(sessionID: UUID) throws -> Data? {
        let db = try database(); defer { sqlite3_close(db) }
        guard try scalar(db, "SELECT count(*) FROM sqlite_master WHERE type='table' AND name='roundtable_table_setups'") == 1 else { return nil }
        let stmt = try statement(db, "SELECT payload FROM roundtable_table_setups WHERE session_id = ?")
        defer { sqlite3_finalize(stmt) }; try bind(sessionID.uuidString, to: stmt, at: 1, db: db)
        let code = sqlite3_step(stmt)
        if code == SQLITE_DONE { return nil }
        guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0), sqlite3_column_bytes(stmt, 0) <= 200_000 else {
            throw SessionStoreError.invalid("The saved table setup is unreadable. Session data was kept.")
        }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
    }
}
