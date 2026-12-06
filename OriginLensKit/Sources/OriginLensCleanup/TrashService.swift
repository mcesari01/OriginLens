import Foundation
import OriginLensCore

/// Moves items to the Trash and back. There is deliberately no API for permanent deletion.
public protocol TrashService: Sendable {
    /// Moves `url` to the Trash and returns its new location when the system reports it.
    func moveToTrash(_ url: URL) throws -> URL?
    /// Moves an item from the Trash back to its original location. Fails if something already exists there.
    func restore(from trashURL: URL, to originalURL: URL) throws
    /// Folder that can be revealed in Finder to show trashed items.
    var trashFolderURL: URL { get }
}

public enum TrashServiceError: Error, LocalizedError, Equatable {
    case destinationExists
    case originalFolderMissing
    case itemMissingFromTrash
    case unsupportedVolume
    case permissionDenied
    case locked
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .destinationExists:
            L10n.string("trash.destinationExists", "Something already exists at the original location, so the item was left in the Trash.")
        case .originalFolderMissing:
            L10n.string("trash.folderMissing", "The original folder no longer exists. Drag the item out of the Trash to a new location instead.")
        case .itemMissingFromTrash:
            L10n.string("trash.missing", "The item is no longer in the Trash. It may have been restored already or the Trash was emptied.")
        case .unsupportedVolume:
            L10n.string("trash.unsupported", "This disk does not support the Trash. OriginLens never deletes permanently, so the item was left in place.")
        case .permissionDenied:
            L10n.string("trash.permission", "OriginLens does not have permission to move this item. It may belong to another user or be outside the folders you granted access to.")
        case .locked:
            L10n.string("trash.locked", "The item is locked or in use.")
        case .failed(let message):
            message
        }
    }

    /// Translates Foundation errors into plain-language reasons.
    public static func from(_ error: any Error) -> TrashServiceError {
        if let error = error as? TrashServiceError { return error }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            switch nsError.code {
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return .permissionDenied
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .itemMissingFromTrash
            case NSFeatureUnsupportedError: return .unsupportedVolume
            case NSFileWriteFileExistsError: return .destinationExists
            case NSFileWriteVolumeReadOnlyError: return .permissionDenied
            default: break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case EPERM, EACCES: return .permissionDenied
            case EBUSY: return .locked
            case EEXIST: return .destinationExists
            default: break
            }
        }
        return .failed(error.localizedDescription)
    }
}

/// The real implementation, backed by `FileManager.trashItem`, which never deletes permanently.
public struct FileManagerTrashService: TrashService {
    public init() {}

    public var trashFolderURL: URL { SystemPaths.userTrash }

    public func moveToTrash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            throw TrashServiceError.from(error)
        }
        return resulting as URL?
    }

    public func restore(from trashURL: URL, to originalURL: URL) throws {
        let manager = FileManager.default
        guard (try? trashURL.checkResourceIsReachable()) == true || manager.fileExists(atPath: trashURL.path) else {
            throw TrashServiceError.itemMissingFromTrash
        }
        guard !manager.fileExists(atPath: originalURL.path) else { throw TrashServiceError.destinationExists }
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: originalURL.deletingLastPathComponent().path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw TrashServiceError.originalFolderMissing
        }
        do {
            // moveItem fails instead of overwriting an existing item.
            try manager.moveItem(at: trashURL, to: originalURL)
        } catch {
            throw TrashServiceError.from(error)
        }
    }
}

/// Moves items into a designated folder instead of the real Trash. Used by tests and the UI-test mode
/// so automated runs never touch the user's Trash. Can simulate failures for specific names.
public final class SimulatedTrashService: TrashService, @unchecked Sendable {
    public let trashFolderURL: URL
    private let lock = NSLock()
    private var failingNames: [String: TrashServiceError]

    public init(trashFolder: URL, failingNames: [String: TrashServiceError] = [:]) {
        trashFolderURL = trashFolder
        self.failingNames = failingNames
    }

    public func setFailure(_ error: TrashServiceError?, forName name: String) {
        lock.lock()
        failingNames[name] = error
        lock.unlock()
    }

    public func moveToTrash(_ url: URL) throws -> URL? {
        lock.lock()
        let failure = failingNames[url.lastPathComponent]
        lock.unlock()
        if let failure { throw failure }
        let manager = FileManager.default
        try manager.createDirectory(at: trashFolderURL, withIntermediateDirectories: true)
        var destination = trashFolderURL.appendingPathComponent(url.lastPathComponent)
        var counter = 2
        while manager.fileExists(atPath: destination.path) || (try? destination.checkResourceIsReachable()) == true {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            destination = trashFolderURL.appendingPathComponent(ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)")
            counter += 1
        }
        do {
            try manager.moveItem(at: url, to: destination)
        } catch {
            throw TrashServiceError.from(error)
        }
        return destination
    }

    public func restore(from trashURL: URL, to originalURL: URL) throws {
        try FileManagerTrashService().restore(from: trashURL, to: originalURL)
    }
}
