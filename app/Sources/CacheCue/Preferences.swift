import AppKit
import CacheCueCore

/// What the person chose in the popover's footer, kept in the app's defaults.
enum Preferences {
    static let themeKey = "appTheme"
    static let languageKey = "appLanguage"
    /// The session the person chose to keep in view.
    static let pinnedSessionKey = "pinnedSession"
    /// A session about to lose its cache comes before the latest one; on unless turned off.
    static let followUrgentKey = "followUrgent"
    /// The two kinds of notification, both off until the person turns them on.
    static let alertCacheKey = "alertCache"
    static let alertQuotaKey = "alertQuota"
    /// Minutes before a one-hour cache runs out that the warning comes.
    static let alertLeadKey = "alertLeadMinutes"
    /// What has been announced already (`AlertLedger`, as JSON).
    static let alertLedgerKey = "alertLedger"
    /// A dot in the menu bar's crescent while a session waits on the person; on unless turned off.
    static let waitingMarkKey = "waitingMark"
    /// The ids of the sessions the person lets the app compact before their cache goes cold.
    static let autoCompactKey = "autoCompactSessions"
    /// The ids of the sessions the person lets the app keep warm before their cache goes cold.
    static let keepWarmKey = "keepWarmSessions"
    /// By session: the cache expiry a compaction or a keep-warm read was last asked for.
    static let autoCompactLedgerKey = "autoCompactLedger"
    /// What a compaction the app asks for tells the summary to keep; empty leaves Claude Code's own prompt.
    static let compactInstructionsKey = "compactInstructions"
    static let defaultCompactInstructions = "Keep file paths, decisions and the reasons for them, and unfinished work."

    /// The ids of the sessions the person chose to leave alone, which stands against the default below.
    static let leaveKey = "leaveSessions"
    /// Keeping every large session warm unless told otherwise; off until the person turns it on.
    static let warmLargeKey = "warmLargeSessions"
    /// The size, in thousands of tokens, from which that applies.
    static let warmLargeTokensKey = "warmLargeThousands"
    static let warmLargeSizes = [100, 200, 400]
    static let defaultWarmLargeSize = 200

    /// Keeping each conversation on this Mac before it is compacted; off until the person turns it on.
    static let archiveKey = "archiveCompactions"
    /// Masking what looks like a credential in what is kept; on unless turned off.
    static let archiveRedactKey = "archiveRedact"
    /// Picking notes out of each summary for the project's next sessions; off until the person turns it on.
    static let notesKey = "memoryNotes"
    /// How many days what is kept stays, one of `Archive.keepChoices`; 0 is for good.
    static let archiveKeepKey = "archiveKeepDays"
    /// The folder the second copy goes under; empty while there is none.
    static let backupFolderKey = "backupFolder"
    /// When the backup was last brought up to date, in epoch seconds.
    static let backupAtKey = "backupAt"
    /// Tells this Mac's notes from another's in the same backup: random, and says nothing about the Mac.
    static let backupMacKey = "backupMac"
    /// The person has answered the one-time offer to turn keeping on.
    static let archiveAskedKey = "archiveAsked"
    /// The person has been told once that what is kept has grown large.
    static let archiveLargeToldKey = "archiveLargeTold"

    /// What the plugin is to be told about keeping conversations.
    static var archiveSettings: Archive.Settings {
        let defaults = UserDefaults.standard
        return Archive.Settings(
            on: defaults.bool(forKey: archiveKey), redact: defaults.object(forKey: archiveRedactKey) as? Bool ?? true,
            notes: defaults.bool(forKey: notesKey))
    }

    static var backupFolder: URL? {
        let path = UserDefaults.standard.string(forKey: backupFolderKey) ?? ""
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }

    static var backupMac: String {
        if let mac = UserDefaults.standard.string(forKey: backupMacKey) { return mac }
        let mac = UUID().uuidString
        UserDefaults.standard.set(mac, forKey: backupMacKey)
        return mac
    }

    /// Before when what was kept is to go; nil while it stays for good.
    static func archiveCutoff(now: Date) -> Date? {
        let days = UserDefaults.standard.integer(forKey: archiveKeepKey)
        guard days > 0, Archive.keepChoices.contains(days) else { return nil }
        return now.addingTimeInterval(-Double(days) * 86400)
    }

    static var leftSessions: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: leaveKey) ?? [])
    }

    /// The size in tokens from which a session is kept warm by default; nil while that is off.
    static var warmAbove: Double? {
        guard UserDefaults.standard.bool(forKey: warmLargeKey) else { return nil }
        let size = UserDefaults.standard.integer(forKey: warmLargeTokensKey)
        return Double(warmLargeSizes.contains(size) ? size : defaultWarmLargeSize) * 1000
    }

    static var showsWaitingMark: Bool {
        UserDefaults.standard.object(forKey: waitingMarkKey) as? Bool ?? true
    }

    static var autoCompactSessions: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: autoCompactKey) ?? [])
    }

    static var keepWarmSessions: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: keepWarmKey) ?? [])
    }

    static var compactInstructions: String? {
        let text = (UserDefaults.standard.string(forKey: compactInstructionsKey) ?? defaultCompactInstructions)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    static var followsUrgent: Bool {
        UserDefaults.standard.object(forKey: followUrgentKey) as? Bool ?? true
    }

    static var alertLead: TimeInterval {
        let minutes = UserDefaults.standard.integer(forKey: alertLeadKey)
        let lead = TimeInterval(minutes * 60)
        return Alerts.leads.contains(lead) ? lead : Alerts.defaultLead
    }

    /// The release this build is, or `dev` for a build that is not one.
    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static var versionLabel: String {
        AppVersion(version) == nil ? version : "v" + version
    }
}

/// Light, dark, or whatever the system is.
enum AppTheme: String, CaseIterable {
    case system, light, dark

    /// The footer's button steps through them in this order.
    var next: AppTheme {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    func label(_ strings: Strings) -> String {
        switch self {
        case .system: return strings.themeSystem
        case .light: return strings.themeLight
        case .dark: return strings.themeDark
        }
    }

    /// Nil hands the choice back to the system.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    @MainActor
    func apply() {
        NSApplication.shared.appearance = appearance
    }

    static func stored(_ raw: String?) -> AppTheme {
        raw.flatMap(AppTheme.init(rawValue:)) ?? .system
    }
}
