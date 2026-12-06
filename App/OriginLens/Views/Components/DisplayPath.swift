import Foundation
import OriginLensCore

/// How a path is shown: the home folder as "~", the way Terminal and Finder's Go to Folder accept it. Shorter paths
/// keep the part that matters visible instead of truncating it.
enum DisplayPath {
    static func abbreviated(_ path: String, home: URL) -> String {
        let homePath = PathUtilities.standardized(home.path)
        if path == homePath { return "~" }
        guard PathUtilities.isPath(path, strictlyInside: homePath) else { return path }
        return "~" + path.dropFirst(homePath.count)
    }
}
