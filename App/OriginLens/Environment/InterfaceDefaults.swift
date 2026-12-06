import Foundation

/// Starting state for the interface's disclosures.
///
/// They start closed — that is the whole point of the content hierarchy. A Debug build can be asked to open
/// them with `-OriginLensExpandDisclosures`, which is how the audit screenshots photograph the second level
/// of the interface. A Release build ignores the argument entirely.
enum InterfaceDefaults {
    static var disclosuresStartOpen: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-OriginLensExpandDisclosures")
        #else
        false
        #endif
    }
}
