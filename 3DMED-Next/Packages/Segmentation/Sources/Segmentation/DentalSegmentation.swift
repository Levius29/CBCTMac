import Core
import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Native model classes, not individual FDI teeth or separate left/right canals.
public enum DentalClass: Int, Codable, CaseIterable, Sendable {
    case upperSkull = 1, mandible, upperTeeth, lowerTeeth, mandibularCanal
    public var coreLabel: StructureLabel {
        switch self {
        case .upperSkull, .mandible: return .bone
        case .upperTeeth, .lowerTeeth: return .tooth
        case .mandibularCanal: return .nerve
        }
    }
}

public enum DentalSegmentationError: Error, Equatable {
    case invalidInput, invalidOutput, processFailed(Int32), staleCase, alreadyPublished
}

/// Only physical patient coordinates cross the package boundary.
public struct DentalBrush: Codable, Sendable {
    public let center: LPSPoint
    public let radiusMM: Double
    public let label: DentalClass
    public let erase: Bool
    public init(center: LPSPoint, radiusMM: Double, label: DentalClass, erase: Bool = false) throws {
        guard center.isFinite, radiusMM.isFinite, radiusMM > 0 else { throw DentalSegmentationError.invalidInput }
        self.center = center; self.radiusMM = radiusMM; self.label = label; self.erase = erase
    }
}

public struct DentalSurface: Codable, Sendable {
    public let label: DentalClass
    public let mesh: Mesh?
}

public enum DentalProgress: String, Codable, Sendable {
    case preparing, inference, correction, surfaces, complete
}

/// Transient, immutable proposal. Never a certified or validated clinical result.
/// The caller retains the original proposal when refining it.
public struct DentalProposal: Sendable {
    public let caseID: UUID
    public let volume: Volume
    public let surfaces: [DentalSurface]
    fileprivate let directory: URL
    fileprivate let input: URL
    fileprivate let structureIDs: [DentalClass: UUID]
    public static let warning = "Proposta automatica da verificare sulle immagini originali. Una struttura mancante non implica assenza anatomica. Non destinata all'uso clinico."

    public func preview() -> [SegmentedStructure] {
        surfaces.map {
            SegmentedStructure(geometry: Object3D(id: structureIDs[$0.label]!, mesh: $0.mesh), label: $0.label.coreLabel)
        }
    }

    /// Explicit human acknowledgement; no automatic commit. Core has no persistent review state.
    /// The published geometries remain unvalidated prototypes.
    public func publish(to store: inout CaseStore, acknowledgedReview: Bool,
                        replacing previous: DentalProposal? = nil) throws {
        guard acknowledgedReview else { throw DentalSegmentationError.invalidInput }
        guard store.value.id == caseID, store.value.volume == volume else { throw DentalSegmentationError.staleCase }
        let items = preview().filter { $0.geometry.mesh != nil }
        guard !items.isEmpty else { throw DentalSegmentationError.invalidOutput }
        let ids = Set(structureIDs.values)
        if let previous {
            guard previous.caseID == caseID, previous.volume == volume,
                  previous.structureIDs == structureIDs else { throw DentalSegmentationError.staleCase }
            let expected = previous.preview().filter { $0.geometry.mesh != nil }
            let current = store.value.segmentedStructures.filter { ids.contains($0.id) }
            guard current.count == expected.count,
                  expected.allSatisfy({ current.contains($0) }) else { throw DentalSegmentationError.staleCase }
        } else {
            guard ids.isDisjoint(with: store.value.segmentedStructures.map(\.id)) else {
                throw DentalSegmentationError.alreadyPublished
            }
        }
        try store.edit {
            $0.segmentedStructures.removeAll { ids.contains($0.id) }
            $0.segmentedStructures.append(contentsOf: items)
        }
    }
}

/// Optional, developer-provisioned offline Python runtime; no downloads or dependency installation.
/// Input is an Imaging-prepared NIfTI in patient coordinates, not arbitrary DICOM.
public struct DentalSegmentationEngine: Sendable {
    public let python: URL
    public let worker: URL
    public let modelFolder: URL
    public let workspace: URL

    public init(python: URL, worker: URL, modelFolder: URL, workspace: URL) throws {
        guard [python, worker, modelFolder, workspace].allSatisfy(\.isFileURL),
              FileManager.default.isExecutableFile(atPath: python.path),
              FileManager.default.fileExists(atPath: worker.path),
              FileManager.default.fileExists(atPath: modelFolder.path),
              FileManager.default.fileExists(atPath: workspace.path)
        else { throw DentalSegmentationError.invalidInput }
        self.python = python; self.worker = worker; self.modelFolder = modelFolder; self.workspace = workspace
    }

    public func segment(input: URL, caseID: UUID, volume: Volume,
                        progress: @escaping @Sendable (DentalProgress) -> Void) async throws -> DentalProposal {
        guard input.isFileURL, FileManager.default.fileExists(atPath: input.path),
              volume.geometry.transform == .identity else { throw DentalSegmentationError.invalidInput }
        return try await perform(input: input, caseID: caseID, volume: volume,
                                 previous: nil, strokes: [], progress: progress)
    }

    public func refine(_ proposal: DentalProposal, strokes: [DentalBrush],
                       progress: @escaping @Sendable (DentalProgress) -> Void) async throws -> DentalProposal {
        guard proposal.directory.deletingLastPathComponent().standardizedFileURL.path == workspace.standardizedFileURL.path else { throw DentalSegmentationError.invalidInput }
        guard !strokes.isEmpty else { return proposal }
        return try await perform(input: proposal.input, caseID: proposal.caseID, volume: proposal.volume,
                                 previous: proposal, strokes: strokes, progress: progress)
    }

    /// Call after previews/refinements using this workspace have been discarded.
    public func discard(_ proposal: DentalProposal) throws {
        guard proposal.directory.deletingLastPathComponent().standardizedFileURL.path == workspace.standardizedFileURL.path else {
            throw DentalSegmentationError.invalidInput
        }
        try FileManager.default.removeItem(at: proposal.directory)
    }

    private func perform(input: URL, caseID: UUID, volume: Volume, previous: DentalProposal?,
                         strokes: [DentalBrush], progress: @escaping @Sendable (DentalProgress) -> Void) async throws -> DentalProposal {
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let fm = FileManager.default
            let dir = workspace.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            var keep = false
            defer { if !keep { try? fm.removeItem(at: dir) } }
            let process = Process()
            process.executableURL = python
            process.currentDirectoryURL = dir
            var args = [worker.path, "--input", input.path, "--output", dir.path, "--model", modelFolder.path]
            if let previous {
                let strokeFile = dir.appendingPathComponent("strokes.json")
                try JSONEncoder().encode(strokes).write(to: strokeFile, options: .atomic)
                args += ["--mask", previous.directory.appendingPathComponent("mask.nii.gz").path, "--strokes", strokeFile.path]
            }
            process.arguments = args
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            progress(.preparing)
            try process.run()
            var last: DentalProgress = .preparing
            let status = dir.appendingPathComponent("progress.txt")
            func stop() {
                let pid = process.processIdentifier
                // Worker establishes its own process group before spawning inference workers.
                if getpgid(pid) == pid { _ = kill(-pid, SIGKILL) }
                if process.isRunning { _ = kill(pid, SIGKILL) }
                process.waitUntilExit()
            }
            do {
                while process.isRunning {
                    try Task.checkCancellation()
                    if let s = try? String(contentsOf: status, encoding: .utf8),
                       let phase = DentalProgress(rawValue: s.trimmingCharacters(in: .whitespacesAndNewlines)),
                       phase != last, phase != .complete {
                        last = phase; progress(phase)
                    }
                    try await Task.sleep(nanoseconds: 150_000_000)
                }
                try Task.checkCancellation()
            } catch {
                stop()
                throw error
            }
            guard process.terminationStatus == 0 else { throw DentalSegmentationError.processFailed(process.terminationStatus) }
            let surfaces = try JSONDecoder().decode([DentalSurface].self, from: Data(contentsOf: dir.appendingPathComponent("surfaces.json")))
            guard surfaces.count == DentalClass.allCases.count,
                  Set(surfaces.map(\.label)) == Set(DentalClass.allCases),
                  surfaces.allSatisfy({ $0.mesh.map { $0.isValid && !$0.triangles.isEmpty } ?? true }),
                  fm.fileExists(atPath: dir.appendingPathComponent("mask.nii.gz").path)
            else { throw DentalSegmentationError.invalidOutput }
            try Task.checkCancellation()
            let ids = previous?.structureIDs ?? Dictionary(uniqueKeysWithValues: DentalClass.allCases.map { ($0, UUID()) })
            keep = true
            progress(.complete)
            return DentalProposal(caseID: caseID, volume: volume, surfaces: surfaces, directory: dir, input: input, structureIDs: ids)
        }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }
}
