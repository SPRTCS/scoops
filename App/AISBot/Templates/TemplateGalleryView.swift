import SwiftUI
import UniformTypeIdentifiers

// MARK: - Kuratierte Vorlagen-Galerie direkt in der App (App 1.5)

struct TemplateGalleryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var items: [(meta: GalleryTemplate, rawTemplate: Data)] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedCategory: String? = nil
    @State private var pickingFile = false

    private var categories: [String] {
        var seen: [String] = []
        for it in items where !seen.contains(it.meta.category) {
            seen.append(it.meta.category)
        }
        return seen
    }

    private var filtered: [(meta: GalleryTemplate, rawTemplate: Data)] {
        guard let cat = selectedCategory else { return items }
        return items.filter { $0.meta.category == cat }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader("Scoop-Vorlagen", icon: "sparkles.rectangle.stack") { dismiss() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Eigene .scoop-Datei wählen
                    Button { pickingFile = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.badge.plus")
                                .appFont(18, weight: .semibold)
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Eigene .scoop-Datei wählen")
                                    .appFont(15, weight: .semibold)
                                    .foregroundStyle(theme.textPrimary)
                                Text("Vorlage aus Dateien oder AirDrop importieren")
                                    .appFont(12.5)
                                    .foregroundStyle(theme.textSecondary)
                            }
                            Spacer()
                            DisclosureChevron()
                        }
                        .padding(14)
                        .themedCard(theme)
                    }
                    .buttonStyle(.plain)

                    if categories.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                filterChip(title: String(localized: "Alle"), active: selectedCategory == nil) {
                                    selectedCategory = nil
                                }
                                ForEach(categories, id: \.self) { cat in
                                    filterChip(title: cat, active: selectedCategory == cat) {
                                        selectedCategory = cat
                                    }
                                }
                            }
                        }
                    }

                    if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 30)
                    } else if let error {
                        Text(error)
                            .appFont(14)
                            .foregroundStyle(theme.danger)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 20)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(filtered, id: \.meta.id) { entry in
                                galleryCard(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
        }
        .background(theme.groupedBackground.ignoresSafeArea())
        .task { await loadGallery() }
        .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.scoopTemplate, .json]) { result in
            if case .success(let url) = result {
                dismiss()
                TemplatePicker.open(url, store: store)
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 660)
        #else
        .presentationDetents([.large])
        #endif
    }

    private func filterChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .appFont(13, weight: .semibold)
                .foregroundStyle(active ? .white : theme.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(active ? theme.accent : theme.surfaceRaised, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func galleryCard(_ entry: (meta: GalleryTemplate, rawTemplate: Data)) -> some View {
        let m = entry.meta
        return Button {
            // Vorschau öffnet `RootView` im onDismiss der Galerie
            store.pendingGalleryTemplate = TemplateSource(data: entry.rawTemplate, fileName: "\(m.name).scoop")
            dismiss()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                MascotView(mascot: m.appearance, size: 54, seed: m.slug, animated: false)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(m.name).appFont(16, weight: .semibold).foregroundStyle(theme.textPrimary)
                        Text(m.label).appFont(12.5).foregroundStyle(theme.textSecondary)
                        Spacer()
                        Text(m.category)
                            .appFont(11, weight: .semibold)
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(theme.accent.opacity(0.12), in: Capsule())
                    }
                    Text(m.tagline)
                        .appFont(13.5)
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if let s = m.skillsCount, s > 0 {
                            Label("\(s)", systemImage: "wand.and.stars")
                        }
                        if let r = m.routinesCount, r > 0 {
                            Label("\(r)", systemImage: "clock")
                        }
                        if let reqs = m.requires, !reqs.isEmpty {
                            Text(reqs.map(\.name).joined(separator: ", "))
                                .lineLimit(1)
                        }
                    }
                    .appFont(11.5)
                    .foregroundStyle(theme.textTertiary)
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .themedCard(theme)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadGallery() async {
        loading = true
        error = nil
        defer { loading = false }
        guard let svc = store.v15Service else {
            error = String(localized: "Keine Verbindung zum Server.")
            return
        }
        do {
            items = try await svc.templateGallery()
        } catch {
            self.error = store.message(error)
        }
    }
}
