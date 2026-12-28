// SPDX-License-Identifier: GPL-2.0-or-later
import SwiftUI
import UIKit

/// A second, independently selectable Home Screen using the current iOS
/// visual language. It shares Husk's real app entries and launch routes; the
/// original Springboard renderer and native-framework path remain intact.
struct LiquidSpringboardView: View {
    let entries: [SpringboardEntry]
    let topInset: CGFloat

    @State private var query = ""
    @State private var page = 0
    @Namespace private var glassNamespace

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
        count: Springboard.Metrics.columns
    )

    private var dockEntries: [SpringboardEntry] {
        entries.filter { $0.id == "app:settings" || $0.id == "app:play" }
    }

    private var searchableEntries: [SpringboardEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let dockIDs = Set(dockEntries.map(\.id))
            return entries.filter { !dockIDs.contains($0.id) }
        }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var pages: [[SpringboardEntry]] {
        SpringboardPager.chunks(searchableEntries, size: Springboard.Metrics.columns * 5)
    }

    var body: some View {
        ZStack {
            SpringboardWallpaper()
            VStack(spacing: 0) {
                topControls

                if searchableEntries.isEmpty {
                    emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TabView(selection: $page) {
                        ForEach(pages.indices, id: \.self) { index in
                            LazyVGrid(columns: columns, alignment: .center, spacing: 24) {
                                ForEach(pages[index]) { entry in
                                    SpringboardIconButton(entry: entry, size: Springboard.Metrics.icon, showsLabel: true)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.horizontal, Springboard.Metrics.margin)
                            .padding(.top, 28)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .padding(.top, 8)
                    pageIndicator
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }

                if query.isEmpty {
                    dock
                        .padding(.horizontal, 18)
                        .padding(.bottom, max(Springboard.Metrics.dockBottom, 18))
                }
            }
        }
        .accessibilityIdentifier("husk-liquid-home")
        .onChange(of: query) { _ in page = 0 }
        .onChange(of: pages.count) { count in
            if page >= count { page = max(0, count - 1) }
        }
    }

    @ViewBuilder
    private var topControls: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 18) {
                VStack(spacing: 18) {
                    header
                        .padding(.top, max(topInset, 24) + 8)
                        .padding(.horizontal, 22)
                    searchField
                        .padding(.horizontal, 22)
                }
            }
        } else {
            VStack(spacing: 18) {
                header
                    .padding(.top, max(topInset, 24) + 8)
                    .padding(.horizontal, 22)
                searchField
                    .padding(.horizontal, 22)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text(context.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                    Text(context.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
            Spacer(minLength: 0)
            Button {
                SpringboardState.open(.settings)
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white.opacity(0.94))
                    .frame(width: 44, height: 44)
                    .huskLiquidGlass(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Husk Settings")
        }
        .shadow(color: .black.opacity(0.24), radius: 5, y: 2)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
            TextField("Search apps", text: $query)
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
        .frame(height: 48)
        .huskLiquidGlass(in: Capsule())
    }

    @ViewBuilder private var pageIndicator: some View {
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

    @ViewBuilder
    private var dock: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 14) { dockSurface }
        } else {
            dockSurface
        }
    }

    private var dockSurface: some View {
        HStack(spacing: 0) {
            ForEach(dockEntries) { entry in
                SpringboardIconButton(entry: entry, size: Springboard.Metrics.dockIcon, showsLabel: false)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Springboard.Metrics.dockHeight)
        .huskLiquidGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "square.grid.2x2" : "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.white.opacity(0.72))
            Text(query.isEmpty ? "Your Home Screen is ready" : "No Apps Found")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
            Text(query.isEmpty ? "Install an app and it will appear here." : "Try another app name.")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.68))
        }
        .multilineTextAlignment(.center)
        .padding(28)
    }
}

private extension View {
    /// Apple's native Liquid Glass on iOS 26+, with a material fallback earlier.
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
