import Darwin
import Foundation
import OriginLensCore
import os
import UniformTypeIdentifiers

public enum RawEntryType: UInt8, Sendable, Hashable {
    case file
    case directory
    case symbolicLink
    case other
}

/// Stage 1 metadata for one directory entry. Never contains file contents.
public struct RawEntry: Sendable, Hashable {
    public var name: String
    public var type: RawEntryType
    public var fileIdentifier: UInt64
    public var device: Int32
    public var linkCount: UInt32
    public var logicalSize: Int64
    public var allocatedSize: Int64
    /// `timeIntervalSinceReferenceDate`, 0 when unknown.
    public var modified: Double
    public var accessed: Double
    public var created: Double
    public var bsdFlags: UInt32
    /// A directory where another volume is mounted, or an automount trigger. Listings describe the folder the
    /// mount covers, so the device and identifier above are not those of the volume it leads to.
    public var isMountPoint: Bool
    /// Non-zero when the file system reported an error for this entry only.
    public var errorCode: Int32

    public init(
        name: String,
        type: RawEntryType,
        fileIdentifier: UInt64 = 0,
        device: Int32 = 0,
        linkCount: UInt32 = 1,
        logicalSize: Int64 = 0,
        allocatedSize: Int64 = 0,
        modified: Double = 0,
        accessed: Double = 0,
        created: Double = 0,
        bsdFlags: UInt32 = 0,
        isMountPoint: Bool = false,
        errorCode: Int32 = 0
    ) {
        self.name = name
        self.type = type
        self.fileIdentifier = fileIdentifier
        self.device = device
        self.linkCount = linkCount
        self.logicalSize = logicalSize
        self.allocatedSize = allocatedSize
        self.modified = modified
        self.accessed = accessed
        self.created = created
        self.bsdFlags = bsdFlags
        self.isMountPoint = isMountPoint
        self.errorCode = errorCode
    }

    public var isHidden: Bool { name.hasPrefix(".") || bsdFlags & UInt32(UF_HIDDEN) != 0 }
    public var isDataless: Bool { bsdFlags & UInt32(SF_DATALESS) != 0 }
    public var isCompressed: Bool { bsdFlags & UInt32(UF_COMPRESSED) != 0 }
    /// One of the startup disk's firmlinks (`/Users`, `/Applications`, `/usr/local`, …): a folder on the
    /// read-only System volume that leads to its counterpart on the Data volume. Both volumes report the same
    /// device, so this flag is the only sign of the crossing before the folder is opened.
    public var isFirmlink: Bool { bsdFlags & UInt32(SF_FIRMLINK) != 0 }
}

/// Identity of a file-system object: device plus inode.
public struct FileSystemIdentity: Sendable, Hashable, Codable {
    public var device: Int32
    public var fileIdentifier: UInt64

    public init(device: Int32, fileIdentifier: UInt64) {
        self.device = device
        self.fileIdentifier = fileIdentifier
    }
}

public enum ListingError: Error, Equatable, Sendable {
    /// Unix permissions deny access (EACCES).
    case permissionDenied
    /// macOS privacy controls or the sandbox deny access (EPERM).
    case privacyProtected
    case notFound
    case notADirectory
    /// The path is a symbolic link; links are never followed.
    case symbolicLink
    /// The directory was replaced since it was discovered.
    case identityChanged
    /// Opening the path led onto another volume than the one it was discovered on: a mount point, or on the
    /// startup disk a firmlink into the Data volume. Carries what was actually opened, so the scanner can decide
    /// whether that crossing is allowed. Nothing was listed.
    case otherVolume(FileSystemIdentity)
    case pathTooLong
    case io(Int32)

    public init(errno code: Int32) {
        switch code {
        case EACCES: self = .permissionDenied
        case EPERM: self = .privacyProtected
        case ENOENT: self = .notFound
        case ENOTDIR: self = .notADirectory
        case ELOOP: self = .symbolicLink
        case ENAMETOOLONG: self = .pathTooLong
        default: self = .io(code)
        }
    }

    public var issueKind: ScanIssue.Kind {
        switch self {
        case .permissionDenied: .permissionDenied
        case .privacyProtected: .privacyProtected
        case .notFound, .notADirectory, .identityChanged: .notFound
        case .otherVolume: .mountPointSkipped
        case .symbolicLink: .symbolicLinkNotFollowed
        case .pathTooLong: .pathTooLong
        case .io: .ioError
        }
    }

    public var detail: String? {
        if case .io(let code) = self { return String(cString: strerror(code)) }
        return nil
    }

    /// Compares the directory that was opened with the one that was discovered. Listings report a mount point or
    /// a firmlink with the identity of the directory it covers, so only opening it shows where it really leads.
    static func verify(_ opened: FileSystemIdentity, expected: FileSystemIdentity?) throws(ListingError) {
        guard let expected, expected != opened else { return }
        throw expected.device == opened.device ? .identityChanged : .otherVolume(opened)
    }
}

/// Lists one directory at a time. Implementations must never follow a symbolic link at `path` and must
/// only report metadata.
public protocol FileEnumerator: Sendable {
    /// Calls `body` for every entry. If `expected` is given, the opened directory must have that identity.
    @discardableResult
    func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity
}

/// Metadata for a single path, without following a final symbolic link.
public func lstatEntry(atPath path: String) -> RawEntry? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    return RawEntry(stat: info, name: (path as NSString).lastPathComponent)
}

extension RawEntry {
    init(stat info: stat, name: String) {
        let type: RawEntryType
        switch info.st_mode & S_IFMT {
        case S_IFREG: type = .file
        case S_IFDIR: type = .directory
        case S_IFLNK: type = .symbolicLink
        default: type = .other
        }
        self.init(
            name: name,
            type: type,
            fileIdentifier: UInt64(info.st_ino),
            device: info.st_dev,
            linkCount: type == .directory ? 1 : UInt32(info.st_nlink),
            logicalSize: type == .directory ? 0 : Int64(info.st_size),
            allocatedSize: type == .directory ? 0 : Int64(info.st_blocks) * 512,
            modified: RawEntry.referenceInterval(info.st_mtimespec),
            accessed: RawEntry.referenceInterval(info.st_atimespec),
            created: RawEntry.referenceInterval(info.st_birthtimespec),
            bsdFlags: info.st_flags
        )
    }

    static let unixToReferenceDateOffset = 978_307_200.0

    static func referenceInterval(_ time: timespec) -> Double {
        guard time.tv_sec != 0 || time.tv_nsec != 0 else { return 0 }
        let value = Double(time.tv_sec) - unixToReferenceDateOffset + Double(time.tv_nsec) / 1_000_000_000
        return value == 0 ? 0.000_001 : value
    }
}

/// Fast enumerator based on `getattrlistbulk(2)`: one system call returns metadata for many entries.
public struct BulkFileEnumerator: FileEnumerator {
    public let bufferSize: Int

    public init(bufferSize: Int = 128 * 1024) {
        self.bufferSize = bufferSize
    }

    private static let commonAttributes: attrgroup_t = {
        var value = attrgroup_t(truncatingIfNeeded: ATTR_CMN_RETURNED_ATTRS)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_NAME)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_ERROR)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_DEVID)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_OBJTYPE)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_CRTIME)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_MODTIME)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_ACCTIME)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_FLAGS)
        value |= attrgroup_t(truncatingIfNeeded: ATTR_CMN_FILEID)
        return value
    }()

    private static let directoryAttributes = attrgroup_t(truncatingIfNeeded: ATTR_DIR_MOUNTSTATUS)

    private static let fileAttributes: attrgroup_t = {
        attrgroup_t(truncatingIfNeeded: ATTR_FILE_LINKCOUNT)
            | attrgroup_t(truncatingIfNeeded: ATTR_FILE_TOTALSIZE)
            | attrgroup_t(truncatingIfNeeded: ATTR_FILE_ALLOCSIZE)
    }()

    @discardableResult
    public func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity {
        // O_NOFOLLOW: a symbolic link at `path` fails with ELOOP instead of being followed.
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = errno
            // With O_DIRECTORY, a symbolic link fails with ENOTDIR rather than ELOOP.
            if code == ENOTDIR || code == ELOOP, lstatEntry(atPath: path)?.type == .symbolicLink {
                throw .symbolicLink
            }
            throw ListingError(errno: code)
        }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw ListingError(errno: errno) }
        let identity = FileSystemIdentity(device: info.st_dev, fileIdentifier: UInt64(info.st_ino))
        try ListingError.verify(identity, expected: expected)

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = Self.commonAttributes
        request.dirattr = Self.directoryAttributes
        request.fileattr = Self.fileAttributes

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }

        while true {
            let count = getattrlistbulk(descriptor, &request, buffer, bufferSize, 0)
            if count == 0 { break }
            if count < 0 {
                let code = errno
                if code == EINTR { continue }
                throw ListingError(errno: code)
            }
            var entryStart = UnsafeRawPointer(buffer)
            for _ in 0..<Int(count) {
                let length = Int(entryStart.loadUnaligned(as: UInt32.self))
                body(Self.parseEntry(at: entryStart))
                entryStart += length
            }
        }
        return identity
    }

    /// Parses one packed entry. Attributes appear in bit order; `ATTR_CMN_ERROR` directly follows the
    /// returned-attributes set, and every attribute is aligned to 4 bytes (see getattrlist(2)).
    private static func parseEntry(at start: UnsafeRawPointer) -> RawEntry {
        var cursor = start + MemoryLayout<UInt32>.size
        let returned = cursor.loadUnaligned(as: attribute_set_t.self)
        cursor += MemoryLayout<attribute_set_t>.size
        let common = returned.commonattr
        let directory = returned.dirattr
        let file = returned.fileattr

        func has(_ group: attrgroup_t, _ attribute: some BinaryInteger) -> Bool {
            group & attrgroup_t(truncatingIfNeeded: attribute) != 0
        }

        var entry = RawEntry(name: "", type: .other)
        if has(common, ATTR_CMN_ERROR) {
            entry.errorCode = Int32(bitPattern: cursor.loadUnaligned(as: UInt32.self))
            cursor += 4
        }
        if has(common, ATTR_CMN_NAME) {
            let reference = cursor.loadUnaligned(as: attrreference_t.self)
            let namePointer = (cursor + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self)
            entry.name = String(cString: namePointer)
            cursor += MemoryLayout<attrreference_t>.size
        }
        if has(common, ATTR_CMN_DEVID) {
            entry.device = cursor.loadUnaligned(as: Int32.self)
            cursor += 4
        }
        if has(common, ATTR_CMN_OBJTYPE) {
            switch cursor.loadUnaligned(as: UInt32.self) {
            case UInt32(VREG.rawValue): entry.type = .file
            case UInt32(VDIR.rawValue): entry.type = .directory
            case UInt32(VLNK.rawValue): entry.type = .symbolicLink
            default: entry.type = .other
            }
            cursor += 4
        }
        if has(common, ATTR_CMN_CRTIME) {
            entry.created = RawEntry.referenceInterval(cursor.loadUnaligned(as: timespec.self))
            cursor += MemoryLayout<timespec>.size
        }
        if has(common, ATTR_CMN_MODTIME) {
            entry.modified = RawEntry.referenceInterval(cursor.loadUnaligned(as: timespec.self))
            cursor += MemoryLayout<timespec>.size
        }
        if has(common, ATTR_CMN_ACCTIME) {
            entry.accessed = RawEntry.referenceInterval(cursor.loadUnaligned(as: timespec.self))
            cursor += MemoryLayout<timespec>.size
        }
        if has(common, ATTR_CMN_FLAGS) {
            entry.bsdFlags = cursor.loadUnaligned(as: UInt32.self)
            cursor += 4
        }
        if has(common, ATTR_CMN_FILEID) {
            entry.fileIdentifier = cursor.loadUnaligned(as: UInt64.self)
            cursor += 8
        }
        // Directory attributes come before file attributes.
        if has(directory, ATTR_DIR_MOUNTSTATUS) {
            let status = cursor.loadUnaligned(as: UInt32.self)
            entry.isMountPoint = status & UInt32(DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER) != 0
            cursor += 4
        }
        if has(file, ATTR_FILE_LINKCOUNT) {
            entry.linkCount = cursor.loadUnaligned(as: UInt32.self)
            cursor += 4
        }
        if has(file, ATTR_FILE_TOTALSIZE) {
            entry.logicalSize = cursor.loadUnaligned(as: Int64.self)
            cursor += 8
        }
        if has(file, ATTR_FILE_ALLOCSIZE) {
            entry.allocatedSize = cursor.loadUnaligned(as: Int64.self)
            cursor += 8
        }
        if entry.type == .directory {
            entry.logicalSize = 0
            entry.allocatedSize = 0
        }
        return entry
    }
}

/// Portable enumerator built on `FileManager` and URL resource values. Slower than `BulkFileEnumerator`;
/// used as a fallback and to cross-check the fast path in tests.
public struct FoundationFileEnumerator: FileEnumerator {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey, .totalFileSizeKey,
        .totalFileAllocatedSizeKey, .contentModificationDateKey, .contentAccessDateKey, .creationDateKey,
        .linkCountKey, .fileIdentifierKey, .isVolumeKey,
    ]

    public init() {}

    @discardableResult
    public func listDirectory(atPath path: String, expected: FileSystemIdentity?, _ body: (RawEntry) -> Void) throws(ListingError) -> FileSystemIdentity {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw ListingError(errno: errno) }
        if info.st_mode & S_IFMT == S_IFLNK { throw .symbolicLink }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw .notADirectory }
        let identity = FileSystemIdentity(device: info.st_dev, fileIdentifier: UInt64(info.st_ino))
        try ListingError.verify(identity, expected: expected)

        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: path, isDirectory: true), includingPropertiesForKeys: Self.keys, options: []
            )
        } catch let error as CocoaError {
            if let underlying = error.userInfo[NSUnderlyingErrorKey] as? POSIXError {
                throw ListingError(errno: underlying.code.rawValue)
            }
            throw error.code == .fileReadNoPermission ? .permissionDenied : .io(EIO)
        } catch {
            throw .io(EIO)
        }

        for url in urls {
            let name = url.lastPathComponent
            var entryInfo = stat()
            let childPath = PathUtilities.appending(name, to: path)
            guard lstat(childPath, &entryInfo) == 0 else {
                body(RawEntry(name: name, type: .other, errorCode: errno))
                continue
            }
            var entry = RawEntry(stat: entryInfo, name: name)
            // `lstat` looks through a mount point, so the entry already describes the volume; flag it anyway,
            // because the startup disk's System and Data volumes share one device number.
            if entry.type == .directory, (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true {
                entry.isMountPoint = true
            }
            if let values = try? url.resourceValues(forKeys: Set(Self.keys)), entry.type == .file {
                entry.logicalSize = Int64(values.totalFileSize ?? values.fileSize ?? Int(entry.logicalSize))
                entry.allocatedSize = Int64(values.totalFileAllocatedSize ?? Int(entry.allocatedSize))
                entry.modified = values.contentModificationDate?.timeIntervalSinceReferenceDate ?? entry.modified
                entry.accessed = values.contentAccessDate?.timeIntervalSinceReferenceDate ?? entry.accessed
                entry.created = values.creationDate?.timeIntervalSinceReferenceDate ?? entry.created
                entry.linkCount = UInt32(values.linkCount ?? Int(entry.linkCount))
            }
            body(entry)
        }
        return identity
    }
}

/// Detects directories macOS presents as a single item (apps, libraries, project bundles).
public enum PackageDetector {
    private static let cache = OSAllocatedUnfairLock<[String: Bool]>(initialState: [
        "app": true, "bundle": true, "photoslibrary": true, "xcodeproj": true, "xcworkspace": true, "xcarchive": true,
        "playground": true, "musiclibrary": true, "tvlibrary": true, "photolibrary": true, "aplibrary": true,
        "fcpbundle": true, "logicx": true, "band": true, "rtfd": true, "pages": true, "numbers": true, "key": true,
        "pvm": true, "vmwarevm": true, "utm": true, "plugin": true, "kext": true, "appex": true, "xpc": true,
        "framework": false, "git": false, "noindex": false,
    ])

    public static func isPackage(directoryName name: String) -> Bool {
        let ext = PathUtilities.fileExtension(of: name)
        guard !ext.isEmpty, ext.count <= 24 else { return false }
        if let known = cache.withLock({ $0[ext] }) { return known }
        let result = UTType(filenameExtension: ext, conformingTo: .directory)?.conforms(to: .package) ?? false
        cache.withLock { $0[ext] = result }
        return result
    }
}
