import Foundation
import ZIPFoundation

private final class ExtractionErrorState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedError: Error?

    func record(_ error: Error) {
        lock.lock()
        if storedError == nil { storedError = error }
        lock.unlock()
    }

    var hasError: Bool {
        lock.lock()
        defer { lock.unlock() }
        return storedError != nil
    }

    var error: Error? {
        lock.lock()
        defer { lock.unlock() }
        return storedError
    }
}

enum ZipImageExtractionError: LocalizedError {
    case cannotOpenArchive
    case missingEntry(String)
    case archiveTooLarge(String)

    var errorDescription: String? {
        switch self {
        case .cannotOpenArchive:
            return "无法读取这个 ZIP"
        case .missingEntry(let path):
            return "ZIP 中缺少图片：\(path)"
        case .archiveTooLarge(let path):
            return "ZIP 中的图片过大：\(path)"
        }
    }
}

/// 只解压 ZIP 里的图片页，并把解压任务分到多个线程：
/// 不再把非图片文件一并落盘，也不再用 `unzipItem` 单线程顺序解压。
enum ZipImageExtractor {
    private struct ImageEntry {
        let path: String
        let uncompressedSize: UInt64
    }

    static func extractImages(
        from zipURL: URL,
        to destination: URL,
        maxConcurrent: Int? = nil
    ) throws -> [URL] {
        guard let archive = Archive(url: zipURL, accessMode: .read) else {
            throw ZipImageExtractionError.cannotOpenArchive
        }

        var seen = Set<String>()
        var entries: [ImageEntry] = []
        for entry in archive {
            guard entry.type == .file else { continue }
            let path = entry.path
            guard !MangaFileOrder.isJunk(relativePath: path) else { continue }
            let ext = (path as NSString).pathExtension.lowercased()
            guard MangaFileOrder.imageExtensions.contains(ext) else { continue }
            guard safeDestination(for: path, in: destination) != nil else { continue }
            guard seen.insert(path).inserted else { continue }
            entries.append(ImageEntry(path: path, uncompressedSize: entry.uncompressedSize))
        }
        guard !entries.isEmpty else { return [] }

        let sortedPaths = MangaFileOrder.sortedRelativePaths(entries.map(\.path))
        let sizeByPath = Dictionary(uniqueKeysWithValues: entries.map { ($0.path, $0.uncompressedSize) })
        let fm = FileManager.default
        var destinations: [URL] = []
        destinations.reserveCapacity(sortedPaths.count)
        for path in sortedPaths {
            guard let dest = safeDestination(for: path, in: destination) else {
                throw ZipImageExtractionError.missingEntry(path)
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            destinations.append(dest)
        }

        let workers = min(max(1, maxConcurrent ?? defaultConcurrency), sortedPaths.count)
        if workers == 1 {
            try extractSingleWorker(
                zipURL: zipURL,
                paths: sortedPaths,
                destinations: destinations,
                sizes: sizeByPath,
                start: 0,
                stride: 1
            )
            return destinations
        }

        let indexByPath = Dictionary(uniqueKeysWithValues: sortedPaths.enumerated().map { ($1, $0) })
        let state = ExtractionErrorState()
        let group = DispatchGroup()

        for worker in 0..<workers {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                do {
                    try extractWithWorkerArchive(
                        zipURL: zipURL,
                        paths: sortedPaths,
                        destinations: destinations,
                        sizes: sizeByPath,
                        indexByPath: indexByPath,
                        worker: worker,
                        workers: workers,
                        state: state
                    )
                } catch {
                    state.record(error)
                }
            }
        }
        group.wait()
        if let error = state.error { throw error }
        return destinations
    }

    private static var defaultConcurrency: Int {
        min(4, max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
    }

    private static func extractSingleWorker(
        zipURL: URL,
        paths: [String],
        destinations: [URL],
        sizes: [String: UInt64],
        start: Int,
        stride: Int
    ) throws {
        guard let archive = Archive(url: zipURL, accessMode: .read) else {
            throw ZipImageExtractionError.cannotOpenArchive
        }
        var wanted = Set(paths[start...].enumerated().filter { $0.offset % stride == 0 }.map(\.element))
        var entriesByPath: [String: Entry] = [:]
        for entry in archive where wanted.contains(entry.path) {
            entriesByPath[entry.path] = entry
            wanted.remove(entry.path)
        }
        var index = start
        while index < paths.count {
            let path = paths[index]
            guard let entry = entriesByPath[path] else {
                throw ZipImageExtractionError.missingEntry(path)
            }
            let maxBytes = 512 * 1024 * 1024
            if sizes[path].map({ $0 > UInt64(maxBytes) }) ?? false {
                throw ZipImageExtractionError.archiveTooLarge(path)
            }
            var data = Data()
            if let size = sizes[path], size > 0, size <= UInt64(maxBytes) { data.reserveCapacity(Int(size)) }
            _ = try archive.extract(entry, skipCRC32: true) { chunk in
                data.append(chunk)
            }
            try data.write(to: destinations[index], options: .atomic)
            index += stride
        }
    }

    private static func extractWithWorkerArchive(
        zipURL: URL,
        paths: [String],
        destinations: [URL],
        sizes: [String: UInt64],
        indexByPath: [String: Int],
        worker: Int,
        workers: Int,
        state: ExtractionErrorState
    ) throws {
        guard let archive = Archive(url: zipURL, accessMode: .read) else {
            throw ZipImageExtractionError.cannotOpenArchive
        }
        var entriesByPath: [String: Entry] = [:]
        for entry in archive {
            guard let index = indexByPath[entry.path], index % workers == worker else { continue }
            entriesByPath[entry.path] = entry
        }
        var index = worker
        while index < paths.count {
            if state.hasError { return }

            let path = paths[index]
            guard let entry = entriesByPath[path] else {
                throw ZipImageExtractionError.missingEntry(path)
            }
            let maxBytes = 512 * 1024 * 1024
            if sizes[path].map({ $0 > UInt64(maxBytes) }) ?? false {
                throw ZipImageExtractionError.archiveTooLarge(path)
            }
            var data = Data()
            if let size = sizes[path], size > 0, size <= UInt64(maxBytes) { data.reserveCapacity(Int(size)) }
            _ = try archive.extract(entry, skipCRC32: true) { chunk in
                data.append(chunk)
            }
            try data.write(to: destinations[index], options: .atomic)
            index += workers
        }
    }

    private static func safeDestination(for relativePath: String, in destination: URL) -> URL? {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else { return nil }
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return destination.appendingPathComponent(relativePath)
    }
}