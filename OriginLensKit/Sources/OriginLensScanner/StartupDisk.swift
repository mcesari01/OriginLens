import Darwin
import Foundation
import OriginLensCore

/// The startup disk as macOS presents it since Catalina: a read-only System volume mounted at `/`, and a Data
/// volume holding everything else, joined by firmlinks — `/Users`, `/Applications`, `/Library`, `/private`,
/// `/usr/local` and a few more — that make the Data volume's folders appear inside the System volume.
///
/// Both volumes report the same device number, so a crossing between them is visible only in the listing: a
/// firmlink carries `SF_FIRMLINK`, and the Data volume's own mount point is listed as a mount point. A scan
/// follows the firmlinks, because they lead to almost everything on the disk, and stays out of
/// `/System/Volumes/Data` when it scans the whole disk: that volume is reached through the firmlinks already,
/// and entering it again would count every file twice.
public enum StartupDisk {
    /// Where macOS mounts the startup disk's Data volume.
    public static let dataMountPath = "/System/Volumes/Data"

    /// The Data volume's mount point when a scan of `rootPath` covers the whole startup disk — and so reaches the
    /// Data volume through the firmlinks — or `nil`.
    public static func dataMountReachedThroughFirmlinks(fromRoot rootPath: String) -> String? {
        guard PathUtilities.standardized(rootPath) == "/", mountPoint(of: dataMountPath) == dataMountPath else { return nil }
        return dataMountPath
    }

    /// The mount point of the volume holding `path`.
    static func mountPoint(of path: String) -> String? {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return withUnsafeBytes(of: &info.f_mntonname) { bytes in
            String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
        }
    }
}

/// What a scan does with a folder that leads onto another volume.
enum VolumeCrossing: Equatable {
    /// Scan it as part of the same disk.
    case enter
    /// The startup disk's Data volume seen through its own mount point: already measured through the firmlinks.
    case alreadyCounted
    /// Another volume: recorded, not entered.
    case skip
}
