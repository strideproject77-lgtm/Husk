// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import PhotosUI

/// Husk's optional, iOS-inspired Home Screen renderer. It uses Husk's real
/// library entries and launch routes; it does not replace or impersonate iOS.
struct LiquidSpringboardView: View {
    let entries: [SpringboardEntry]
    let topInset: CGFloat

    @ObservedObject private var layout = SpringboardLayoutStore.shared
    @State private var query = ""
    @State private var page = 0
    @State private var showingEditor = false
    @State private var showingAppLibrary = false
    @State private var selectedFolder: SpringboardFolder?
    @FocusState private var searchFocused: Bool
    @Namespace private var folderNamespace

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
        count: Springboard.Metrics.columns
    )

    private var entryMap: [String: SpringboardEntry] {
        Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    private var visibleCells: [HomeCell] {
        let folders = Dictionary(uniqueKeysWithValues: layout.folders.map { ($0.id, $0) })
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return layout.orderedIDs.compactMap { id in
            if let folder = folders[id] {
                guard trimmed.isEmpty || folder.name.localizedCaseInsensitiveContains(trimmed)
                    || folder.memberIDs.contains(where: { entryMap[$0]?.title.localizedCaseInsensitiveContains(trimmed) == true }) else { return nil }
                return .folder(folder)
            }
            guard let entry = entryMap[id] else { return nil }
            let docked = layout.dockIDs.contains(id)
            guard !docked || !trimmed.isEmpty else { return nil }
            guard trimmed.isEmpty
                || entry.title.localizedCaseInsensitiveContains(trimmed)
                || entry.id.localizedCaseInsensitiveContains(trimmed) else { return nil }
            return .entry(entry)
        }
    }

    private var pages: [[HomeCell]] {
        SpringboardPager.chunks(visibleCells, size: Springboard.Metrics.columns * 5)
    }

    private var dockEntries: [SpringboardEntry] {
        layout.dockIDs.compactMap { entryMap[$0] }.prefix(4).map { $0 }
    }

    var body: some View {
        ZStack {
            SpringboardWallpaper()
            VStack(spacing: 0) {
                SpringboardStatusBar(topInset: topInset)
                topControls
                if searchFocused || !query.isEmpty {
                    searchSuggestions
                        .padding(.horizontal, 22)
                        .padding(.top, 8)
                }
                widgetStrip
                    .padding(.horizontal, 20)
                    .padding(.top, 17)

                if visibleCells.isEmpty {
                    emptyState
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TabView(selection: $page) {
                        ForEach(pages.indices, id: \.self) { index in
                            LazyVGrid(columns: columns, alignment: .center, spacing: 23) {
                                ForEach(pages[index]) { cell in
                                    cellView(cell)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.horizontal, Springboard.Metrics.margin)
                            .padding(.top, 25)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .padding(.top, 5)
                    pageIndicator
                        .padding(.top, 5)
                        .padding(.bottom, 9)
                }

                if query.isEmpty {
                    dock
                        .padding(.horizontal, 17)
                        .padding(.bottom, max(Springboard.Metrics.dockBottom, 18))
                }
            }
        }
        .accessibilityIdentifier("husk-liquid-home")
        .onAppear { layout.reconcile(entries: entries) }
        .onChange(of: entries.map(\.id)) { _ in layout.reconcile(entries: entries) }
        .onChange(of: query) { _ in page = 0 }
        .onChange(of: pages.count) { count in
            if page >= count { page = max(0, count - 1) }
        }
        .sheet(isPresented: $showingEditor) {
            SpringboardHomeEditor(entries: entries)
        }
        .sheet(isPresented: $showingAppLibrary) {
            SpringboardAppLibrarySheet(entries: entries)
        }
        .sheet(item: $selectedFolder) { folder in
            SpringboardFolderSheet(folder: folder, entries: entries, namespace: folderNamespace)
        }
    }

    private enum HomeCell: Identifiable {
        case entry(SpringboardEntry)
        case folder(SpringboardFolder)

        var id: String {
            switch self {
            case .entry(let entry): return entry.id
            case .folder(let folder): return folder.id
            }
        }
    }

    @ViewBuilder
    private func cellView(_ cell: HomeCell) -> some View {
        switch cell {
        case .entry(let entry):
            entryCell(entry)
        case .folder(let folder):
            Button { selectedFolder = folder } label: {
                VStack(spacing: Springboard.Metrics.labelGap) {
                    SpringboardFolderArtwork(folder: folder, entries: entryMap)
                        .matchedGeometryEffect(id: folder.id, in: folderNamespace)
                        .frame(width: Springboard.Metrics.icon, height: Springboard.Metrics.icon)
                    Text(folder.name)
                        .font(.system(size: Springboard.Metrics.label, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .modifier(SpringboardJiggle(active: layout.isEditing, phase: Double(abs(cell.id.hashValue % 100)) / 100))
            }
            .buttonStyle(.plain)
            .onDrag {
                guard layout.isEditing else { return NSItemProvider() }
                layout.draggingID = folder.id
                return NSItemProvider(object: folder.id as NSString)
            }
            .onDrop(of: [UTType.text], delegate: SpringboardReorderDropDelegate(targetID: folder.id, store: layout))
            .contextMenu {
                Button("Ungroup Apps", systemImage: "rectangle.3.group") {
                    layout.removeFolder(folder.id)
                }
            }
        }
    }

    @ViewBuilder
    private func entryCell(_ entry: SpringboardEntry) -> some View {
        Group {
            if layout.isEditing {
                SpringboardIconButton(entry: entry)
                    .onDrag {
                        layout.draggingID = entry.id
                        return NSItemProvider(object: entry.id as NSString)
                    }
                    .onDrop(of: [UTType.text], delegate: SpringboardReorderDropDelegate(targetID: entry.id, store: layout))
            } else {
                SpringboardIconButton(entry: entry)
            }
        }
        .modifier(SpringboardJiggle(active: layout.isEditing, phase: Double(abs(entry.id.hashValue % 100)) / 100))
        .overlay(alignment: .topTrailing) {
            if layout.isEditing {
                Image(systemName: layout.dockIDs.contains(entry.id) ? "pin.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(layout.dockIDs.contains(entry.id) ? .yellow : .white)
                    .background(Circle().fill(.black.opacity(0.55)))
                    .offset(x: 5, y: -5)
                    .onTapGesture {
                        layout.setDock(entry.id, enabled: !layout.dockIDs.contains(entry.id))
                    }
                    .accessibilityLabel(layout.dockIDs.contains(entry.id) ? "Remove from dock" : "Add to dock")
            }
        }
    }

    @ViewBuilder
    private var topControls: some View {
        VStack(spacing: 15) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(context.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(.system(size: 35, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        layout.isEditing.toggle()
                    }
                } label: {
                    Image(systemName: layout.isEditing ? "checkmark" : "slider.horizontal.3")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 43, height: 43)
                        .huskLiquidGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layout.isEditing ? "Finish editing Home Screen" : "Edit Home Screen")

                Button { showingAppLibrary = true } label: {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 43, height: 43)
                        .huskLiquidGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open App Library")

                Button { SpringboardState.open(.settings) } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.94))
                        .frame(width: 43, height: 43)
                        .huskLiquidGlass(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Husk Settings")
            }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                TextField("Search apps and folders", text: $query)
                    .focused($searchFocused)
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .tint(.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 47)
            .huskLiquidGlass(in: Capsule())
        }
        .padding(.horizontal, 22)
        .padding(.top, 7)
    }

    /// Recent launches and live library matches; never fabricated suggestion entries.
    private var searchSuggestions: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches: [SpringboardEntry]
        if trimmed.isEmpty {
            matches = layout.recentIDs.compactMap { entryMap[$0] }.prefix(5).map { $0 }
        } else {
            matches = entries
                .filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                .prefix(5)
                .map { $0 }
        }

        return Group {
            if !matches.isEmpty {
                HStack(spacing: 10) {
                    ForEach(matches) { entry in
                        Button {
                            searchFocused = false
                            query = ""
                            entry.open()
                        } label: {
                            VStack(spacing: 5) {
                                SpringboardIconArt(entry: entry, size: 34)
                                    .frame(width: 36, height: 36)
                                Text(entry.title)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(maxWidth: 64)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .huskLiquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityLabel(trimmed.isEmpty ? "Recently opened apps" : "Search suggestions")
            }
        }
    }

    private var widgetStrip: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date.now.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(Date.now.formatted(.dateTime.day()))
                        .font(.system(size: 31, weight: .semibold, design: .rounded))
                    Text(Date.now.formatted(.dateTime.month(.abbreviated)))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                Text("Calendar")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .frame(maxWidth: .infinity, minHeight: 77, alignment: .leading)
            .padding(.horizontal, 15)
            .huskLiquidGlass(in: RoundedRectangle(cornerRadius: 21, style: .continuous))

            SpringboardBatteryWidget()
                .frame(maxWidth: .infinity, minHeight: 77, alignment: .leading)
                .padding(.horizontal, 15)
                .huskLiquidGlass(in: RoundedRectangle(cornerRadius: 21, style: .continuous))
        }
    }

    private var pageIndicator: some View {
        Group {
            if pages.count > 1 {
                HStack(spacing: 7) {
                    ForEach(pages.indices, id: \.self) { index in
                        Capsule()
                            .fill(.white.opacity(index == page ? 0.95 : 0.35))
                            .frame(width: index == page ? 17 : 6, height: 6)
                            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: page)
                    }
                }
                .accessibilityLabel("Page \(page + 1) of \(pages.count)")
            }
        }
    }

    private var dock: some View {
        HStack(spacing: 0) {
            ForEach(dockEntries) { entry in
                SpringboardIconButton(entry: entry, size: Springboard.Metrics.dockIcon, showsLabel: false)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if layout.isEditing {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(.red, .white)
                                .offset(x: 2, y: -4)
                                .onTapGesture { layout.setDock(entry.id, enabled: false) }
                        }
                    }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Springboard.Metrics.dockHeight)
        .huskLiquidGlass(in: RoundedRectangle(cornerRadius: Springboard.Metrics.dockRadius, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
        .onDrop(of: [UTType.text], delegate: SpringboardDockDropDelegate(store: layout, validEntryIDs: Set(entries.map(\.id))))
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "square.grid.2x2" : "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white.opacity(0.72))
            Text(query.isEmpty ? "Your Home Screen is ready" : "No Apps Found")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
            Text(query.isEmpty ? "Import an APK to add its app icon." : "Try another app name.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.68))
        }
        .multilineTextAlignment(.center)
        .padding(28)
    }
}

private struct SpringboardBatteryWidget: View {
    @State private var level = SpringboardBattery.read()
    @State private var charging = SpringboardBattery.readCharging()

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: charging ? "battery.100percent.bolt" : "battery.100percent")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Text("\(Int(level * 100))%")
                    .font(.system(size: 19, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(charging ? Color.green : Color.white.opacity(0.9))
                        .frame(width: geo.size.width * CGFloat(level))
                }
            }
            .frame(height: 5)
            Text(charging ? "Charging" : "Battery")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in refresh() }
    }

    private func refresh() {
        level = SpringboardBattery.read()
        charging = SpringboardBattery.readCharging()
    }
}

private struct SpringboardAppLibrarySheet: View {
    let entries: [SpringboardEntry]
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [SpringboardEntry] {
        entries.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        NavigationView {
            List(filtered) { entry in
                Button {
                    dismiss()
                    entry.open()
                } label: {
                    HStack(spacing: 13) {
                        SpringboardIconArt(entry: entry, size: 38)
                            .frame(width: 42, height: 42)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Text(entry.title)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "Search apps and games")
            .navigationTitle("App Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct SpringboardFolderArtwork: View {
    let folder: SpringboardFolder
    let entries: [String: SpringboardEntry]
    var size: CGFloat = Springboard.Metrics.icon

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(.ultraThinMaterial)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 3) {
                ForEach(folder.memberIDs.prefix(4), id: \.self) { id in
                    if let entry = entries[id] {
                        SpringboardIconArt(entry: entry, size: size * 0.36)
                            .frame(width: size * 0.37, height: size * 0.37)
                            .clipShape(RoundedRectangle(cornerRadius: size * 0.08, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: size * 0.08).fill(.white.opacity(0.18))
                            .frame(width: size * 0.37, height: size * 0.37)
                    }
                }
            }
            .padding(8)
        }
        .frame(width: size, height: size)
        .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).stroke(.white.opacity(0.2), lineWidth: 0.7))
    }
}

private struct SpringboardFolderSheet: View {
    let folder: SpringboardFolder
    let entries: [SpringboardEntry]
    let namespace: Namespace.ID
    @ObservedObject private var layout = SpringboardLayoutStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var folderName = ""

    private var members: [SpringboardEntry] {
        let map = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        return folder.memberIDs.compactMap { map[$0] }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 22), count: 4)

    var body: some View {
        ZStack {
            SpringboardWallpaper().overlay(Color.black.opacity(0.14))
            VStack(spacing: 18) {
                SpringboardFolderArtwork(folder: folder, entries: Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) }), size: 92)
                    .matchedGeometryEffect(id: folder.id, in: namespace)
                    .padding(.top, 18)
                TextField("Folder name", text: $folderName)
                    .font(.system(size: 18, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.top, 28)
                    .onAppear { folderName = folder.name }
                LazyVGrid(columns: columns, spacing: 25) {
                    ForEach(members) { entry in
                        SpringboardIconButton(entry: entry)
                            .contextMenu {
                                Button("Remove from Folder", systemImage: "rectangle.portrait.and.arrow.right") {
                                    layout.removeFromFolder(entry.id, folderID: folder.id)
                                }
                            }
                    }
                }
                .padding(.horizontal, 24)
                Spacer()
                HStack(spacing: 12) {
                    Button("Save Name") { layout.renameFolder(folder.id, name: folderName) }
                        .buttonStyle(.borderedProminent)
                    Button("Done") { dismiss() }
                        .buttonStyle(.bordered)
                }
                .padding(.bottom, 20)
            }
        }
    }
}

private struct SpringboardHomeEditor: View {
    let entries: [SpringboardEntry]
    @ObservedObject private var layout = SpringboardLayoutStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedForFolder = Set<String>()
    @State private var folderName = "Folder"

    var body: some View {
        NavigationView {
            List {
                Section("Favourite Dock (up to 4)") {
                    ForEach(entries) { entry in
                        Toggle(isOn: Binding(
                            get: { layout.dockIDs.contains(entry.id) },
                            set: { layout.setDock(entry.id, enabled: $0) }
                        )) {
                            Label(entry.title, systemImage: entry.app == nil ? "app.fill" : "square.grid.2x2")
                        }
                        .disabled(!layout.dockIDs.contains(entry.id) && layout.dockIDs.count >= 4)
                    }
                }

                Section {
                    TextField("Folder name", text: $folderName)
                    ForEach(entries) { entry in
                        Toggle(isOn: Binding(
                            get: { selectedForFolder.contains(entry.id) },
                            set: { enabled in
                                if enabled { selectedForFolder.insert(entry.id) }
                                else { selectedForFolder.remove(entry.id) }
                            }
                        )) {
                            Text(entry.title)
                        }
                    }
                    Button {
                        layout.createFolder(name: folderName, memberIDs: Array(selectedForFolder))
                        selectedForFolder.removeAll()
                        folderName = "Folder"
                    } label: {
                        Label("Create Folder", systemImage: "folder.badge.plus")
                    }
                    .disabled(selectedForFolder.count < 2)
                } header: {
                    Text("Create a Folder")
                } footer: {
                    Text("Select at least two apps. Apps move into the new folder and can be restored by ungrouping it.")
                }

                Section("Wallpaper") {
                    ForEach(Springboard.WallpaperKind.allCases) { kind in
                        Button {
                            UserDefaults.standard.set(kind.rawValue, forKey: Springboard.WallpaperKind.key)
                            UserDefaults.standard.set(false, forKey: SpringboardWallpaperStore.customEnabledKey)
                            NotificationCenter.default.post(name: .springboardWallpaperChanged, object: nil)
                        } label: {
                            HStack {
                                Text(kind.title)
                                Spacer()
                                if UserDefaults.standard.string(forKey: Springboard.WallpaperKind.key) == kind.rawValue {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    if #available(iOS 16.0, *) {
                        SpringboardPhotoWallpaperPicker()
                    } else {
                        Text("Photo wallpapers require iOS 16 or later.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Home Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

@available(iOS 16.0, *)
private struct SpringboardPhotoWallpaperPicker: View {
    @State private var selection: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label("Choose Photo Wallpaper", systemImage: "photo")
        }
        .onChange(of: selection) { item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data),
                      let jpeg = image.jpegData(compressionQuality: 0.86) else { return }
                do {
                    try SpringboardWallpaperStore.save(jpeg)
                    UserDefaults.standard.set(true, forKey: SpringboardWallpaperStore.customEnabledKey)
                    NotificationCenter.default.post(name: .springboardWallpaperChanged, object: nil)
                } catch {
                    HuskLog.log("home", "Could not save wallpaper: \(error.localizedDescription)")
                }
            }
        }
    }
}

/// iOS-style, continuously animated icon wobble while the Home Screen is editable.
private struct SpringboardJiggle: ViewModifier {
    let active: Bool
    let phase: Double

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: !active)) { context in
            let angle = active
                ? sin(context.date.timeIntervalSinceReferenceDate * 13 + phase * 6.283) * 1.15
                : 0
            content
                .rotationEffect(.degrees(angle))
                .animation(.spring(response: 0.24, dampingFraction: 0.72), value: active)
        }
    }
}

private struct SpringboardReorderDropDelegate: DropDelegate {
    let targetID: String
    let store: SpringboardLayoutStore

    func dropEntered(info: DropInfo) {
        guard store.isEditing, let source = store.draggingID, source != targetID else { return }
        withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.78)) {
            store.move(source, before: targetID)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        store.draggingID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

private struct SpringboardDockDropDelegate: DropDelegate {
    let store: SpringboardLayoutStore
    let validEntryIDs: Set<String>

    func performDrop(info: DropInfo) -> Bool {
        guard store.isEditing, let id = store.draggingID, validEntryIDs.contains(id) else { return false }
        store.setDock(id, enabled: true)
        store.draggingID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

private extension View {
    /// Native Liquid Glass on iOS 26+, with a material fallback for older iOS.
    @ViewBuilder
    func huskLiquidGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
        }
    }
}
