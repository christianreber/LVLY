import Foundation
import SQLite3
import Vision

// Used only on the Analyzer actor. A missing, locked or corrupt cache is a cache miss.
// Photos and exports never go in the database. A row is invalidated on a content,
// capture date, favorite, analysis schema or OS change.
final class AnalysisIndex {
    struct Entry: Codable {
        let id: String
        let date: Date
        let favorite: Bool
        let sharpness: Double
        let aesthetics: Double?
        let utility: Bool
        let samples: Data
        let feature: Data?

        init(_ value: Assessment) throws {
            id = value.id
            date = value.time
            favorite = value.favorite
            sharpness = value.sharpness
            aesthetics = value.aesthetics
            utility = value.utility
            samples = Data(value.pixels)
            feature = try value.print.map {
                try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true)
            }
        }

        func result() throws -> Assessment {
            let observation = try feature.flatMap {
                try NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: $0)
            }
            return Assessment(
                id: id, time: date, favorite: favorite, sharpness: sharpness, aesthetics: aesthetics,
                utility: utility, print: observation, pixels: Array(samples))
        }
    }

    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let encoder = PropertyListEncoder()
    private let decoder = PropertyListDecoder()

    init?(folder: URL = URL.cachesDirectory.appendingPathComponent("PickMyPhotos-Index", isDirectory: true)) {
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete])
        } catch { return nil }
        let file = folder.appendingPathComponent("scores.sqlite")
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { return nil }
        sqlite3_exec(db, "PRAGMA secure_delete=ON; PRAGMA synchronous=NORMAL;", nil, nil, nil)
        guard
            sqlite3_exec(
                db, "CREATE TABLE IF NOT EXISTS scores (k TEXT PRIMARY KEY, entry BLOB NOT NULL, digest BLOB)",
                nil, nil, nil) == SQLITE_OK
        else { return nil }
        encoder.outputFormat = .binary
    }
    deinit { sqlite3_close(db) }

    func clear() { sqlite3_exec(db, "DELETE FROM scores", nil, nil, nil) }
    func batch(_ changes: () -> Void) {
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        changes()
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    func restore(keeping keys: Set<String>, reading: Bool, receive: (String, Assessment, Data?) -> Void) {
        var query: OpaquePointer?
        let sql = reading ? "SELECT k,entry,digest FROM scores" : "SELECT k FROM scores"
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK else { return }
        var invalid: [String] = []
        func blob(_ i: Int32) -> Data? {
            guard let p = sqlite3_column_blob(query, i) else { return nil }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(query, i)))
        }
        while sqlite3_step(query) == SQLITE_ROW {
            guard let text = sqlite3_column_text(query, 0) else { continue }
            let key = String(cString: text)
            guard keys.contains(key) else {
                invalid.append(key)
                continue
            }
            guard reading else { continue }
            autoreleasepool {
                guard let payload = blob(1), let value = try? decoder.decode(Entry.self, from: payload).result()
                else {
                    invalid.append(key)
                    return
                }
                receive(key, value, blob(2))
            }
        }
        sqlite3_finalize(query)
        if !invalid.isEmpty {
            batch {
                for key in invalid { write("DELETE FROM scores WHERE k=?", key, nil) }
            }
        }
    }

    func store(_ item: Assessment, key: String) {
        guard let data = try? encoder.encode(Entry(item)) else { return }
        write("INSERT OR REPLACE INTO scores(k,entry) VALUES(?,?)", key, data)
    }
    func storeHash(_ data: Data, key: String) {
        write("UPDATE scores SET digest=?2 WHERE k=?1", key, data)
    }
    private func write(_ sql: String, _ key: String, _ payload: Data?) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, key, -1, transient)
        if let payload {
            _ = payload.withUnsafeBytes {
                sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), transient)
            }
        }
        sqlite3_step(stmt)
    }
}
