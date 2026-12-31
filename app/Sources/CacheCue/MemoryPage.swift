import AppKit
import CacheCueCore
import SwiftUI

extension Memory.Kind {
    var symbol: String {
        switch self {
        case .decision: return "checkmark.seal"
        case .preference: return "heart"
        case .pitfall: return "exclamationmark.triangle"
        case .fact: return "info.circle"
        }
    }

    func label(_ strings: Strings) -> String {
        switch self {
        case .decision: return strings.kindDecision
        case .preference: return strings.kindPreference
        case .pitfall: return strings.kindPitfall
        case .fact: return strings.kindFact
        }
    }
}

/// Where the notes and the saved conversations are looked after.
struct MemoryPage: View {
    @ObservedObject var memory: MemoryModel
    let strings: Strings
    let language: Language
    /// The folders of the sessions open now, the one in view first.
    let openProjects: [String]
    var isPreview = false
    @AppStorage(Preferences.backupFolderKey) private var backupFolder = ""

    /// Brings back what this Mac does not have, and says what came of it.
    private var restoring: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Button { memory.restore(openProjects: openProjects) } label: {
                    HStack(spacing: 6) {
                        Glyph(symbol: "arrow.counterclockwise", size: 10, weight: .bold)
                        Text(strings.backupRestore).font(.rounded(11, .bold))
                    }
                    .foregroundColor(.brandAccent).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if memory.backupError != nil {
                    Text(strings.backupFailed).font(.rounded(10)).foregroundColor(.tone(.crit))
                        .fixedSize(horizontal: false, vertical: true)
                } else if let restored = memory.restored {
                    Text(String(format: strings.backupRestored, restored.files))
                        .font(.rounded(10)).foregroundColor(.secondaryText)
                    if restored.waiting > 0 {
                        Text(String(format: strings.backupWaiting, restored.waiting))
                            .font(.rounded(10)).foregroundColor(.tone(.warn)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            NotesCard(memory: memory, strings: strings, openProjects: openProjects, isPreview: isPreview)
            if !memory.sessions.isEmpty {
                ConversationsCard(memory: memory, strings: strings, language: language, isPreview: isPreview)
            }
            if !backupFolder.isEmpty || isPreview { restoring }
        }
        .padding(12)
        .onAppear { memory.refresh(openProjects: openProjects) }
        // A compaction while the page is open may have brought a copy and notes.
        .onChange(of: memory.archive.compactions) { _ in memory.refresh(openProjects: openProjects) }
    }
}

/// A title for a card's list, as the settings' groups have theirs.
private struct ListTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).font(.rounded(9, .bold)).foregroundColor(.secondaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The three dots at the end of a row and what they offer; painted alone in the off-screen render.
private struct RowMenu<Items: View>: View {
    let label: String
    let isPreview: Bool
    @ViewBuilder var items: Items

    private var dots: some View { Glyph(symbol: "ellipsis", size: 11, weight: .bold).foregroundColor(.secondaryText) }

    var body: some View {
        if isPreview {
            dots
        } else {
            Menu { items } label: { dots.frame(width: 18, height: 14).contentShape(Rectangle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(label)
        }
    }
}

/// One project's notes: read, searched, added to, changed and deleted.
private struct NotesCard: View {
    @ObservedObject var memory: MemoryModel
    let strings: Strings
    let openProjects: [String]
    let isPreview: Bool

    /// The project chosen, by its folder; nil follows the session in view.
    @State private var chosen: String?
    @State private var search = ""
    /// The note being changed, by its id; an empty one is a new note.
    @State private var editing: String?
    @State private var draft = ""
    @State private var kind = Memory.Kind.decision

    /// With this many notes a search field is worth its room.
    private static let searchFrom = 6

    private var project: Memory.Project? {
        if let chosen, let project = memory.projects.first(where: { $0.id == chosen }) { return project }
        return openProjects.lazy.compactMap { cwd in memory.projects.first { $0.cwd == cwd } }.first
            ?? memory.projects.first { !$0.notes.isEmpty } ?? memory.projects.first
    }

    /// The newest first, less those the search leaves out.
    private var shown: [Memory.Note] {
        let notes = (project?.notes ?? []).reversed()
        let words = search.trimmingCharacters(in: .whitespaces)
        return words.isEmpty ? Array(notes) : notes.filter { $0.text.localizedStandardContains(words) }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ListTitle(text: strings.memoryNotes)
                    Spacer(minLength: 8)
                    if let project { picker(project) }
                }
                if (project?.notes.count ?? 0) >= Self.searchFrom {
                    TextField(strings.memorySearch, text: $search)
                        .textFieldStyle(.roundedBorder).font(.rounded(10))
                }
                if project?.notes.isEmpty ?? true {
                    Text(strings.memoryEmpty).font(.rounded(11)).foregroundColor(.secondaryText)
                }
                ForEach(shown) { note in
                    if editing == note.id { editor(isNew: false) } else { row(note) }
                }
                if let error = memory.error {
                    Text(error).font(.rounded(10)).foregroundColor(.tone(.crit)).fixedSize(horizontal: false, vertical: true)
                }
                if editing == "" {
                    editor(isNew: true)
                } else if project != nil {
                    Button { begin("", text: "") } label: {
                        HStack(spacing: 4) {
                            Glyph(symbol: "plus", size: 9, weight: .bold)
                            Text(strings.memoryAdd).font(.rounded(11, .bold))
                        }
                        .foregroundColor(.brandAccent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// A project's name, with its parent folder where another has the same.
    private func name(_ project: Memory.Project) -> String {
        guard memory.projects.filter({ $0.name == project.name }).count > 1 else { return project.name }
        return (project.cwd as NSString).abbreviatingWithTildeInPath
    }

    @ViewBuilder private func picker(_ project: Memory.Project) -> some View {
        let label = HStack(spacing: 4) {
            Text(name(project)).font(.rounded(11, .semibold)).lineLimit(1).truncationMode(.middle)
            Glyph(symbol: "chevron.up.chevron.down", size: 8)
        }
        .foregroundColor(.secondaryText)
        if isPreview || memory.projects.count < 2 {
            Text(name(project)).font(.rounded(11, .semibold)).lineLimit(1).truncationMode(.middle)
                .foregroundColor(.secondaryText)
        } else {
            Menu {
                ForEach(memory.projects) { other in
                    Button("\(name(other)) (\(other.notes.count))") {
                        chosen = other.id
                        editing = nil
                        search = ""
                    }
                }
            } label: { label }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(name(project))
        }
    }

    private func row(_ note: Memory.Note) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: note.kind.symbol).font(.system(size: 10, weight: .semibold)).frame(width: 14)
                .foregroundColor(note.kind == .pitfall ? .tone(.warn) : .brandAccent)
                .accessibilityLabel(note.kind.label(strings))
                .help(note.kind.label(strings))
            Text(note.text).font(.rounded(11)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            RowMenu(label: strings.memoryManage, isPreview: isPreview) {
                if let source = Memory.source(of: note) {
                    Button(strings.memorySource) { NSWorkspace.shared.activateFileViewerSelecting([source]) }
                }
                Button(strings.edit) { begin(note.id, text: note.text) }
                Button(strings.delete, role: .destructive) { delete(note) }
            }
        }
    }

    private func editor(isNew: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if isNew {
                ChoiceRow(
                    title: strings.memoryAdd,
                    options: Memory.Kind.allCases.map { (value: $0, label: $0.label(strings)) }, selection: $kind)
            }
            TextField(strings.memoryNotes, text: $draft, axis: .vertical)
                .textFieldStyle(.roundedBorder).font(.rounded(11)).lineLimit(2...6)
            HStack(spacing: 12) {
                Button(strings.save) { save(isNew: isNew) }
                    .foregroundColor(.brandAccent).disabled(text.isEmpty)
                Button(strings.cancel) { editing = nil }.foregroundColor(.secondaryText)
            }
            .buttonStyle(.plain).font(.rounded(11, .bold))
        }
    }

    /// The draft as it would be kept: one line, no longer than a note may be.
    private var text: String {
        String(draft.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(Memory.noteMax))
    }

    private func begin(_ id: String, text: String) {
        draft = text
        editing = id
    }

    private func save(isNew: Bool) {
        guard let project, let id = editing, !text.isEmpty else { return }
        if memory.apply(isNew ? .add(text, kind) : .rewrite(id: id, text), to: project, openProjects: openProjects) {
            editing = nil
        }
    }

    /// A note deleted is gone from every version kept, so it is asked about first.
    private func delete(_ note: Memory.Note) {
        guard let project, MemoryModel.confirms(
            strings.delete, detail: note.text, action: strings.delete, cancel: strings.cancel) else { return }
        memory.apply(.remove(id: note.id), to: project, openProjects: openProjects)
    }
}

/// The saved conversations by session, the latest first.
private struct ConversationsCard: View {
    @ObservedObject var memory: MemoryModel
    let strings: Strings
    let language: Language
    let isPreview: Bool

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                ListTitle(text: strings.memoryConversations)
                ForEach(memory.sessions) { session in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(session.project).font(.rounded(11, .semibold)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                if let latest = session.latest {
                                    Text(latest.shortText(language)).font(.rounded(10)).foregroundColor(.secondaryText).lineLimit(1).fixedSize()
                                }
                            }
                            Text(String(format: strings.archiveUsage, session.compactions, Archive.sizeText(session.bytes)))
                                .font(.rounded(10)).foregroundColor(.secondaryText)
                        }
                        .monospacedDigit()
                        .accessibilityElement(children: .combine)
                        RowMenu(label: strings.memoryManage, isPreview: isPreview) {
                            Button(strings.archiveReveal) { NSWorkspace.shared.activateFileViewerSelecting([session.folder]) }
                            Button(strings.archiveTrash) { memory.trash(session) }
                        }
                    }
                }
            }
        }
    }
}
