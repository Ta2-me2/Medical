import Foundation

/// What this Mac remembers about one library and the library itself does not
/// hold: the incoming folder, the person shown last, the lab names the owner
/// said are different tests.
///
/// The key is the library's folder, not its archive: a copy of a library keeps
/// the original's ids and must not take its settings over. So a rename, which
/// moves the folder, has to bring the settings along (DECISIONS п. 22).
nonisolated enum LibrarySettings: String, CaseIterable {
    case incomingFolder
    case selectedPerson
    case dismissedLabDuplicates

    func key(for library: URL) -> String {
        rawValue + ":" + FilePath.normalised(library)
    }

    /// Gives the settings of a renamed library to its new folder.
    static func move(from old: URL, to new: URL, in defaults: UserDefaults = .standard) {
        // Changing only the capitals renames the folder on disk too.
        for setting in allCases {
            let was = setting.key(for: old), now = setting.key(for: new)
            guard was != now, let value = defaults.object(forKey: was) else { continue }
            defaults.set(value, forKey: now)
            defaults.removeObject(forKey: was)
        }
    }
}
