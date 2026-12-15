import Darwin
import Foundation

enum BackupRegression {
    static func verifyRelink(in root: URL) throws {
        let folder = root.appendingPathComponent("single-series", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("single.dcm")
        try DICOMFixture.image(z: [0, 1.3], values: Array(0...11)).write(to: file)
        let direct = try Volume.read(file), series = try Volume.read(folder)
        precondition(direct.fingerprint == series.fingerprint && direct.dicomSeries == nil && series.dicomSeries != nil)
        let link = ScanLink(bookmark: Data([1]), fileName: file.lastPathComponent, fingerprint: direct.fingerprint!)
        let folderLink = ScanLink(bookmark: Data([2]), fileName: folder.lastPathComponent,
                                  fingerprint: series.fingerprint!, dicomSeries: series.dicomSeries)
        let study = PatientStudy(title: "CT", date: Date(timeIntervalSince1970: 0), link: link)
        let patient = LibraryPatient(name: "Fixture", studies: [study])
        let original = LibraryBackup(library: StudyLibrary(patients: [patient]), studies: [:])
        var relinked = original
        relinked.library.patients[0].studies[0].link = folderLink
        for (index, pair) in [(original, relinked), (relinked, original)].enumerated() {
            let target = root.appendingPathComponent("relink-\(index)")
            try pair.0.restore(at: target)
            let incoming = try LibraryBackup.decode(pair.1.data())
            try incoming.restore(at: target)
            try incoming.restore(at: target)
            let restored = try LibraryBackup.snapshot(at: target)
            precondition(restored == pair.0, "Lost the local grant or duplicated the study")
        }
        let target = root.appendingPathComponent("relink-1")
        for difference in 0..<4 {
            var changed = relinked
            switch difference {
            case 0: changed.library.patients[0].studies[0].link.dicomSeries = "1.2.3.999"
            case 1: changed.library.patients[0].studies[0].title = "Other"
            case 2: changed.library.patients[0].studies[0].date = Date(timeIntervalSince1970: 1)
            default:
                changed.library.patients[0].studies[0].link = ScanLink(bookmark: Data([3]),
                    fileName: "other.dcm", fingerprint: String(repeating: "a", count: 64))
            }
            do { try changed.restore(at: target); fatalError("A divergent study was merged") }
            catch BackupError.conflict {}
            let after = try LibraryBackup.snapshot(at: target)
            precondition(after == relinked)
        }
        print("PASS · file/folder backup merge in both directions, local grant retention and genuine conflicts")
    }

    // Run in a separate process so the descriptor limit never affects the app or the build.
    static func verifyScale(in root: URL) throws {
        var limit = rlimit()
        precondition(getrlimit(RLIMIT_NOFILE, &limit) == 0 && limit.rlim_max <= 256)
        let notes = StudyNotes()
        let documents = Dictionary(uniqueKeysWithValues: (0..<4096).map { (String(format: "%064d", $0), notes) })
        let archive = LibraryBackup(library: StudyLibrary(), studies: documents)
        let target = root.appendingPathComponent("maximum")
        let decoded = try LibraryBackup.decode(archive.data())
        try decoded.restore(at: target)
        let snapshot = try LibraryBackup.snapshot(at: target)
        precondition(snapshot == archive)
        print("PASS · restored and read back 4096 documents with a hard limit of \(limit.rlim_max) descriptors")

        let recovery = root.appendingPathComponent("partial")
        let data = try JSONEncoder().encode(notes)
        let updates = documents.keys.sorted().prefix(300).map {
            StoreAccess.Update(path: "Studies/" + $0 + ".json", before: nil, after: data)
        }
        let journal = recovery.appendingPathComponent(".PendingImport.json")
        let encoded = try JSONEncoder().encode(StoreAccess.Journal(version: 1, updates: updates))
        try StoreAccess.atomicWrite(encoded, to: journal)
        try StoreAccess.atomicWrite(data, to: recovery.appendingPathComponent(updates[0].path))
        let recovered = try LibraryBackup.snapshot(at: recovery)
        precondition(Set(recovered.studies.keys) == Set(documents.keys.sorted().prefix(300)))
        precondition(recovered.studies.values.allSatisfy { $0 == notes })
        precondition(!FileManager.default.fileExists(atPath: journal.path))

        let conflict = root.appendingPathComponent("late-conflict")
        let pending = conflict.appendingPathComponent(".PendingImport.json")
        try StoreAccess.atomicWrite(encoded, to: pending)
        let last = conflict.appendingPathComponent(updates.last!.path)
        var edit = notes
        edit.automaticArchRevision = 19
        let changed = try JSONEncoder().encode(edit)
        try StoreAccess.atomicWrite(changed, to: last)
        do { _ = try LibraryBackup.snapshot(at: conflict); fatalError("Recovery ignored a late conflict") }
        catch StudyStoreError.changed {}
        let remaining = try Data(contentsOf: pending)
        let preserved = try Data(contentsOf: last)
        precondition(remaining == encoded && preserved == changed)
        precondition(!FileManager.default.fileExists(atPath: conflict.appendingPathComponent(updates[0].path).path))
        print("PASS · 300-document journal recovery and last-entry conflict before any write")
    }

    static func verifyConcurrentImport(in root: URL) async throws {
        let target = root.appendingPathComponent("parallel-imports")
        let patients = (0..<8).map { LibraryPatient(name: "Patient \($0)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for patient in patients {
                group.addTask {
                    let input = LibraryBackup(library: StudyLibrary(patients: [patient]), studies: [:])
                    try input.restore(at: target)
                }
            }
            try await group.waitForAll()
        }
        let snapshot = try LibraryBackup.snapshot(at: target)
        precondition(snapshot.library.patients.count == patients.count && patients.allSatisfy(snapshot.library.patients.contains))
        print("PASS · concurrent imports preserve all independent patient records")
    }
}
