import AppKit
import CacheCueCore
import SwiftUI

/// How much is kept, turning to a warning once it is a lot.
struct ArchiveUsageLine: View {
    let archive: Archive.Usage
    let strings: Strings

    var body: some View {
        Text(String(format: strings.archiveUsage, archive.compactions, Archive.sizeText(archive.bytes)))
            .font(.rounded(10)).monospacedDigit()
            .foregroundColor(archive.isLarge ? .tone(.warn) : .secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The choices for moving what was kept to the Trash: by age, then everything.
struct ArchiveTrashMenu: View {
    let memory: MemoryModel
    let strings: Strings

    var body: some View {
        Menu {
            ForEach(Archive.ages, id: \.self) { days in
                Button(String(format: strings.archiveOlder, days)) { memory.trash(olderThan: days) }
            }
            Button(strings.archiveAll, action: confirmAll)
        } label: {
            Text(strings.archiveTrash).font(.rounded(10, .semibold)).foregroundColor(.secondaryText)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// Everything kept is a lot to move on one click: asked once more, with how much it is.
    private func confirmAll() {
        let archive = memory.archive
        if MemoryModel.confirms(
            "\(strings.archiveTrash): \(strings.archiveAll)",
            detail: String(format: strings.archiveUsage, archive.compactions, Archive.sizeText(archive.bytes)),
            action: strings.archiveTrash, cancel: strings.cancel) {
            memory.trash(olderThan: nil)
        }
    }
}

/// The settings for keeping conversations and taking notes from them.
struct MemorySettings: View {
    @ObservedObject var memory: MemoryModel
    let strings: Strings
    let language: Language
    let archives: Bool
    let setArchives: (Bool) -> Void
    let manage: () -> Void
    var isPreview = false

    @AppStorage(Preferences.archiveRedactKey) private var redacts = true
    @AppStorage(Preferences.notesKey) private var takesNotes = false
    @AppStorage(Preferences.archiveKeepKey) private var keepDays = 0

    var body: some View {
        SwitchRow(
            title: strings.archiveToggle, isOn: Binding(get: { archives }, set: { setArchives($0) }), isPreview: isPreview)
        if archives {
            SwitchRow(
                title: strings.archiveRedact, isOn: Binding(get: { redacts }, set: { redacts = $0; memory.sync() }),
                isPreview: isPreview)
            VStack(alignment: .leading, spacing: 4) {
                SwitchRow(
                    title: strings.memoryToggle,
                    isOn: Binding(get: { takesNotes || isPreview }, set: { takesNotes = $0; memory.sync() }),
                    isPreview: isPreview)
                // It spends the person's own usage: said where it is turned on.
                Text(strings.memoryNote).font(.rounded(10)).foregroundColor(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // What was kept stays reachable after keeping is turned off.
        if archives || memory.archive.compactions > 0 {
            ChoiceRow(
                title: strings.archiveKeepFor,
                options: Archive.keepChoices.map { days in
                    (value: days, label: days == 0 ? strings.keepForever : String(format: strings.keepDays, days))
                },
                selection: Binding(get: { isPreview ? 0 : keepDays }, set: choose))
            HStack(spacing: 10) {
                ArchiveUsageLine(archive: memory.archive, strings: strings)
                Spacer(minLength: 0)
                if !isPreview {
                    Button(strings.archiveReveal, action: memory.reveal)
                        .buttonStyle(.plain).font(.rounded(10, .semibold)).foregroundColor(.secondaryText)
                    ArchiveTrashMenu(memory: memory, strings: strings)
                }
            }
        }
        BackupRow(memory: memory, strings: strings, language: language, isPreview: isPreview)
        Button(action: manage) {
            HStack(spacing: 4) {
                Text(strings.memoryManage).font(.rounded(11, .bold))
                Glyph(symbol: "chevron.forward", size: 8, weight: .bold)
            }
            .foregroundColor(.brandAccent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A shorter time moves copies to the Trash there and then, so it is asked about first.
    private func choose(_ days: Int) {
        guard days != keepDays else { return }
        let isShorter = days > 0 && (keepDays == 0 || days < keepDays)
        if isShorter, !MemoryModel.confirms(
            "\(strings.archiveKeepFor): \(String(format: strings.keepDays, days))",
            detail: String(format: strings.keepConfirm, days), action: strings.save, cancel: strings.cancel) {
            return
        }
        keepDays = days
        memory.count(tidying: isShorter)
    }
}

/// Where the second copy goes, and how the last one went.
struct BackupRow: View {
    @ObservedObject var memory: MemoryModel
    let strings: Strings
    let language: Language
    var isPreview = false
    @AppStorage(Preferences.backupFolderKey) private var folder = ""

    private static let home = FileManager.default.homeDirectoryForCurrentUser

    /// The place chosen by the name it goes by: the two clouds by theirs, a folder by its own.
    private var placeName: String {
        if isPreview { return strings.backupICloud }
        if folder.isEmpty { return strings.backupOff }
        if folder == Backup.iCloudDrive(home: Self.home)?.path { return strings.backupICloud }
        if folder.contains("/Library/CloudStorage/GoogleDrive-") { return "Google Drive" }
        return (folder as NSString).lastPathComponent
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(placeName).font(.rounded(11, .semibold)).lineLimit(1).truncationMode(.middle)
            Glyph(symbol: "chevron.up.chevron.down", size: 8)
        }
        .foregroundColor(.secondaryText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(strings.backupTo).font(.rounded(11, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if isPreview {
                    label
                } else {
                    Menu {
                        Button(strings.backupOff) { memory.chooseBackup(nil) }
                        if let cloud = Backup.iCloudDrive(home: Self.home) {
                            Button(strings.backupICloud) { begin(at: cloud) }
                        }
                        if let drive = Backup.googleDrive(home: Self.home) {
                            Button("Google Drive…") { pick(startingAt: drive) }
                        }
                        Button(strings.backupOther) { pick(startingAt: nil) }
                    } label: { label }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(strings.backupTo)
                        .accessibilityValue(placeName)
                }
            }
            if !folder.isEmpty || isPreview {
                if let error = memory.backupError {
                    Text(strings.backupFailed).font(.rounded(10)).foregroundColor(.tone(.crit))
                        .fixedSize(horizontal: false, vertical: true)
                        .help(error)
                } else if let at = isPreview ? Date() : memory.backupAt {
                    Text(String(format: strings.backupDone, at.shortText(language)))
                        .font(.rounded(10)).foregroundColor(.secondaryText).monospacedDigit()
                }
            }
        }
    }

    /// The person picks the folder themselves: Google Drive names its own in the account's language.
    private func pick(startingAt start: URL?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = start
        panel.message = strings.backupTo
        panel.prompt = strings.backupChoose
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        begin(at: folder)
    }

    /// Conversations may leave this Mac from here on: said before the first one does.
    private func begin(at folder: URL) {
        guard folder.path != self.folder, MemoryModel.confirms(
            "\(strings.backupTo): \(FileManager.default.displayName(atPath: folder.path))",
            detail: strings.backupConfirm, action: strings.backupTurnOn, cancel: strings.cancel) else { return }
        memory.chooseBackup(folder)
    }
}
