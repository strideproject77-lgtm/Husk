// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import SwiftUI

/// A user-created group on Husk's in-app Home Screen. The group is local to
/// Husk and never changes the iOS SpringBoard or another app's icon layout.
struct SpringboardFolder: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var memberIDs: [String]

    init(id: String = "folder:" + UUID().uuidString, name: String, memberIDs: [String]) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
    }
}

/// Persists Home Screen ordering, folders and the four favourite dock slots.
/// IDs always point to real SpringboardEntry values supplied by ContentView.
@MainActor
final class SpringboardLayoutStore: ObservableObject {
    static let shared = SpringboardLayoutStore()

    private enum Key {
        static let order = "husk.springboard.layout.order.v1"
        static let dock = "husk.springboard.layout.dock.v1"
        static let folders = "husk.springboard.layout.folders.v1"
        static let recent = "husk.springboard.layout.recent.v1"
    }

    @Published private(set) var orderedIDs: [String] = []
    @Published private(set) var dockIDs: [String] = []
    @Published private(set) var folders: [SpringboardFolder] = []
    @Published var isEditing = false
    @Published var draggingID: String?
    @Published private(set) var recentIDs: [String] = []

    private init() { restore() }

    /// Record a real launch for Home Screen suggestions.
    func recordOpened(_ id: String) {
        recentIDs.removeAll { $0 == id }
        recentIDs.insert(id, at: 0)
        recentIDs = Array(recentIDs.prefix(8))
        UserDefaults.standard.set(recentIDs, forKey: Key.recent)
    }

    /// Reconcile stored state with the live library after an import, uninstall,
    /// hide/unhide or package refresh. New apps are appended; stale IDs disappear.
    func reconcile(entries: [SpringboardEntry]) {
        let valid = Set(entries.map(\.id))
        let folderIDs = Set(folders.flatMap(\.memberIDs))
        let validFolderIDs = Set(folders.map(\.id))
        var nextOrder = orderedIDs.filter { valid.contains($0) || validFolderIDs.contains($0) }
        nextOrder = nextOrder.filter { !folderIDs.contains($0) }
        for entry in entries where !nextOrder.contains(entry.id) && !folderIDs.contains(entry.id) {
            nextOrder.append(entry.id)
        }

        let nextFolders = folders.compactMap { folder -> SpringboardFolder? in
            let members = folder.memberIDs.filter { valid.contains($0) }
            guard members.count >= 2 else { return nil }
            var updated = folder
            updated.memberIDs = members
            return updated
        }
        for folder in folders where !nextFolders.contains(where: { $0.id == folder.id }) {
            let remaining = folder.memberIDs.filter { valid.contains($0) }
            if !remaining.isEmpty {
                let oldIndex = orderedIDs.firstIndex(of: folder.id) ?? nextOrder.count
                let restored = remaining.filter { !nextOrder.contains($0) }
                let insertionIndex = min(oldIndex, nextOrder.count)
                nextOrder.insert(contentsOf: restored, at: insertionIndex)
            }
        }
        let liveFolderIDs = Set(nextFolders.map(\.id))
        nextOrder = nextOrder.filter { !validFolderIDs.contains($0) || liveFolderIDs.contains($0) }
        if nextOrder != orderedIDs { orderedIDs = nextOrder }
        if nextFolders != folders { folders = nextFolders }
        let nextDock = dockIDs.filter { valid.contains($0) && !folderIDs.contains($0) }
        if nextDock != dockIDs { dockIDs = Array(nextDock.prefix(4)) }
        persist()
    }

    func move(_ sourceID: String, before targetID: String) {
        guard sourceID != targetID,
              let source = orderedIDs.firstIndex(of: sourceID),
              let target = orderedIDs.firstIndex(of: targetID) else { return }
        var next = orderedIDs
        next.remove(at: source)
        let adjustedTarget = source < target ? target - 1 : target
        let insertion = min(max(adjustedTarget, 0), next.count)
        next.insert(sourceID, at: insertion)
        orderedIDs = next
        persist()
    }

    func move(_ sourceID: String, to index: Int) {
        guard let source = orderedIDs.firstIndex(of: sourceID) else { return }
        var next = orderedIDs
        next.remove(at: source)
        next.insert(sourceID, at: min(max(index, 0), next.count))
        orderedIDs = next
        persist()
    }

    func createFolder(name: String, memberIDs: [String]) {
        var seen = Set<String>()
        let members = memberIDs.filter { seen.insert($0).inserted && orderedIDs.contains($0) }
        guard members.count >= 2 else { return }
        let firstIndex = members.compactMap { orderedIDs.firstIndex(of: $0) }.min() ?? orderedIDs.count
        let folder = SpringboardFolder(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Folder" : name, memberIDs: members)
        dockIDs.removeAll { members.contains($0) }
        var next = orderedIDs.filter { !members.contains($0) }
        next.insert(folder.id, at: min(firstIndex, next.count))
        orderedIDs = next
        folders.append(folder)
        persist()
    }

    func renameFolder(_ id: String, name: String) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        folders[index].name = trimmed
        persist()
    }

    func removeFolder(_ id: String) {
        guard let folder = folders.first(where: { $0.id == id }) else { return }
        folders.removeAll { $0.id == id }
        if let index = orderedIDs.firstIndex(of: id) {
            orderedIDs.remove(at: index)
            orderedIDs.insert(contentsOf: folder.memberIDs, at: min(index, orderedIDs.count))
        }
        persist()
    }

    func setDock(_ id: String, enabled: Bool) {
        if enabled {
            guard !dockIDs.contains(id), dockIDs.count < 4 else { return }
            dockIDs.append(id)
        } else {
            dockIDs.removeAll { $0 == id }
        }
        persist()
    }

    func addToFolder(_ entryID: String, folderID: String) {
        guard let folderIndex = folders.firstIndex(where: { $0.id == folderID }),
              orderedIDs.contains(entryID),
              !folders[folderIndex].memberIDs.contains(entryID) else { return }
        folders[folderIndex].memberIDs.append(entryID)
        orderedIDs.removeAll { $0 == entryID }
        dockIDs.removeAll { $0 == entryID }
        persist()
    }

    func removeFromFolder(_ entryID: String, folderID: String) {
        guard let folderIndex = folders.firstIndex(where: { $0.id == folderID }),
              let memberIndex = folders[folderIndex].memberIDs.firstIndex(of: entryID) else { return }
        folders[folderIndex].memberIDs.remove(at: memberIndex)
        if folders[folderIndex].memberIDs.count < 2 {
            removeFolder(folderID)
        } else {
            orderedIDs.append(entryID)
            persist()
        }
    }

    func persist() {
        let defaults = UserDefaults.standard
        defaults.set(orderedIDs, forKey: Key.order)
        defaults.set(dockIDs, forKey: Key.dock)
        if let data = try? JSONEncoder().encode(folders) {
            defaults.set(data, forKey: Key.folders)
        }
    }

    private func restore() {
        let defaults = UserDefaults.standard
        orderedIDs = defaults.stringArray(forKey: Key.order) ?? []
        dockIDs = defaults.stringArray(forKey: Key.dock) ?? ["app:settings", "app:play"]
        recentIDs = defaults.stringArray(forKey: Key.recent) ?? []
        if let data = defaults.data(forKey: Key.folders),
           let decoded = try? JSONDecoder().decode([SpringboardFolder].self, from: data) {
            folders = decoded
        }
    }
}
