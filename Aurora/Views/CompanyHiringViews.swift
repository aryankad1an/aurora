import SwiftUI
import UIKit

// MARK: - Chips

/// A small labelled chip: a fact about a company or a source.
struct TagChip: View {
    let text: String
    var systemImage: String?
    var tint: Color = .inkMuted
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            // A chip wider than the card wraps inside it, at every text size: held
            // to one line, a long role ran off the card's edge.
            Text(text)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                .multilineTextAlignment(.leading)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            // A capsule's ends cut into the first line of a chip that wraps; half a
            // one-line chip's height still reads as a capsule.
            let shape = RoundedRectangle(cornerRadius: typeSize.isAccessibilitySize ? 14 : 12, style: .continuous)
            shape.fill(tint.opacity(0.16))
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension HiringRoute {
    /// Off-campus routes in the reply green (the ones that work from outside),
    /// campus and intern routes in slate, an unclear one in the muted ink.
    var tint: Color {
        switch category {
        case .offCampus: .statusDone
        case .campusOrIntern: .slate
        case .unclear: .inkMuted
        }
    }
}

// MARK: - The company screen's hiring card

/// Where to apply and what it pays: the company's website and careers page as
/// two tiles, then the package its valid sources state, how it hires
/// freshers, and what it is, in plain label and value rows. Everything that's
/// unknown is simply left out, and with nothing known so is the card.
struct HiringPanel: View {
    let job: Job
    let sources: [CompanySource]?
    /// Its LinkedIn, X and Facebook pages, from the vault; nil until loaded.
    var socialLinks: KeyRing.CompanyLinks?
    var onShowSources: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let package = StatedPackage(sources ?? [])
        // Side by side, until the text is too large for two tiles to share a row.
        let links = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        let facts = factList
        let showsPackage = job.isFresher || !package.isEmpty
        let website = job.websiteLink, careers = job.careersLink
        let hasLinks = website != nil || careers != nil
        let hasFacts = showsPackage || !facts.isEmpty
        if hasLinks || hasFacts || !(socialLinks?.shown ?? []).isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if hasLinks {
                    links {
                        if let website {
                            LinkTile(title: "Website", systemImage: "globe", url: website,
                                     provenance: LinkProvenance.label(job.websiteSource))
                        }
                        if let careers {
                            LinkTile(title: "Careers", systemImage: "briefcase", url: careers,
                                     provenance: LinkProvenance.label(job.careersSource))
                        }
                    }
                }
                if let shown = socialLinks?.shown, !shown.isEmpty {
                    SocialLinksRow(links: shown)
                }

                if hasFacts {
                    VStack(alignment: .leading, spacing: 10) {
                        if showsPackage { packageRow(package) }
                        ForEach(facts, id: \.label) { fact in
                            FactRow(label: fact.label) { fact.value }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .insetPanel()
                }
            }
            .padding(16)
            .panel()
        }
    }

    /// The package, which opens the sources it comes from.
    private func packageRow(_ package: StatedPackage) -> some View {
        Button(action: onShowSources) {
            // Centred: a spinner has no baseline, and on one it stood the row up taller.
            HStack(alignment: .center, spacing: 8) {
                FactRow(label: "Package") {
                    if let headline = package.headline {
                        let count = package.sources.count
                        Text("\(Text(headline).font(.display(17)).foregroundStyle(Color.ink))  \(Text("\(count) source\(count == 1 ? "" : "s")").font(.caption).foregroundStyle(Color.inkFaint))")
                    } else {
                        Text("Not stated").foregroundStyle(Color.inkFaint)
                    }
                }
                if sources == nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.inkFaint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Package, \(package.headline ?? "not stated")")
        .accessibilityHint("Shows the sources")
    }

    /// The rest, in the order they're shown: how it hires, when, what it is,
    /// which batches and which roles.
    private var factList: [(label: String, value: Text)] {
        var list: [(String, Text)] = []
        if !job.hiringRoutes.isEmpty {
            // Each route in its own colour (off-campus in the reply green), as words.
            let routes = job.hiringRoutes.enumerated().map { index, route in
                Text("\(index == 0 ? "" : ", ")\(Text(route.title).foregroundStyle(route.tint))")
            }
            list.append(("Hiring", routes.reduce(Text("")) { Text("\($0)\($1)") }))
        }
        if let opens = job.usuallyOpens?.trimmingCharacters(in: .whitespaces), !opens.isEmpty {
            list.append(("Opens", Text(opens)))
        }
        if let type = job.companyType?.trimmingCharacters(in: .whitespaces), !type.isEmpty {
            list.append(("Type", Text(type)))
        }
        if !job.batches.isEmpty {
            list.append(("Batches", Text(job.batches.joined(separator: " · "))))
        }
        let roles = RoleTitle.cleaned(job.fresherRoles)
        if !roles.isEmpty {
            list.append(("Roles", Text(roles.joined(separator: ", "))))
        }
        return list
    }
}

/// A company's LinkedIn, X and Facebook pages, one chip each, under its
/// website and careers tiles.
private struct SocialLinksRow: View {
    let links: [(title: String, url: URL)]
    @Environment(\.openURL) private var openURL

    var body: some View {
        WrappingHStack(spacing: 6, lineSpacing: 6) {
            ForEach(links, id: \.title) { link in
                Button {
                    Haptics.tap()
                    openURL(link.url)
                } label: {
                    TagChip(text: link.title, systemImage: "arrow.up.right", tint: .inkMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(link.title) page")
                .accessibilityHint(CompanyLink.display(link.url))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One fact: a muted label and its value. The labels share one column width,
/// so the values start in the same place; at large text sizes the label sits
/// over its value instead.
private struct FactRow<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 72

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            Text(label)
                .font(.footnote)
                .foregroundStyle(.inkMuted)
                .lineLimit(1)
                .frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
            value
                .font(.subheadline)
                .foregroundStyle(.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A link as a tile: what it is, where it goes. Opens in the browser; held, it
/// says where the link came from and offers to copy it.
private struct LinkTile: View {
    let title: String
    let systemImage: String
    let url: URL
    let provenance: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            Haptics.tap()
            openURL(url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.ink)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.ink)
                    Text(CompanyLink.display(url))
                        .font(.caption)
                        .foregroundStyle(.inkMuted)
                        .lineLimit(1)
                        // The host leads and the path is what gives way: cut in the
                        // middle, a careers link read "adobe…ienced".
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .insetPanel()
            .contentShape(.rect)
        }
        .buttonStyle(CardPress())
        .contextMenu {
            // Where the link came from heads its actions.
            Section(provenance.map { "Found via \($0)" } ?? "") {
                Button { openURL(url) } label: { Label("Open", systemImage: "safari") }
                Button {
                    UIPasteboard.general.url = url
                    Haptics.success()
                } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            }
        }
        .accessibilityLabel("\(title), \(CompanyLink.display(url))")
        .accessibilityHint(provenance.map { "Found via \($0). Opens in the browser." } ?? "Opens in the browser")
    }
}

// MARK: - Sources

/// A preview of a company's sources on its screen: the three that matter most,
/// and the way to all of them.
struct SourcesPreview: View {
    let sources: [CompanySource]?
    var onShowAll: () -> Void
    var onAdd: () -> Void

    var body: some View {
        let valid = (sources ?? []).filter(\.isValid).sortedForDisplay()
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("Sources")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if sources == nil {
                    ProgressView().controlSize(.small)
                } else if (sources ?? []).isEmpty {
                    Button("Add", action: onAdd)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                } else {
                    Button("See All", action: onShowAll)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.borderless)
                }
            }
            ForEach(valid.prefix(3)) { source in
                Divider().overlay(Color.hairline)
                SourceRowContent(source: source, compact: true)
                    .contentShape(.rect)
                    .onTapGesture(perform: onShowAll)
            }
        }
        .padding(14)
        .panel()
    }

}

/// One source: its route as a tile, the role, where and when it was seen, and
/// the package it states.
struct SourceRowContent: View {
    let source: CompanySource
    var compact = false

    private var details: String {
        [source.origin, source.dateLabel, source.location, source.batch.map { "Batch \($0)" }]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        let route = source.hiringRoute
        HStack(alignment: .top, spacing: 12) {
            HaloMark(symbol: route?.systemImage ?? "doc.text",
                     tint: source.isValid ? (route?.tint ?? Color.inkMuted) : Color.inkFaint,
                     size: compact ? 32 : Theme.Avatar.small)
            VStack(alignment: .leading, spacing: 4) {
                Text(source.title)
                    .font(compact ? Font.subheadline.weight(.semibold) : Font.headline)
                    .foregroundStyle(source.isValid ? Color.ink : Color.inkMuted)
                    .strikethrough(!source.isValid, color: .inkFaint)
                    .lineLimit(2)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.inkMuted)
                    .lineLimit(compact ? 1 : 2)
                if !compact || source.package != nil || !source.isValid {
                    // Side by side, or stacked where large text leaves no room.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { chips }
                        VStack(alignment: .leading, spacing: 4) { chips }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if source.link != nil {
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.inkFaint)
                    .padding(.top, 4)
            }
        }
        .opacity(source.isValid ? 1 : 0.7)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var chips: some View {
        if !source.isValid {
            InvalidPill()
        }
        if let package = source.package {
            StatusChip(text: package, systemImage: "banknote", color: source.isValid ? Color.clay : Color.inkFaint)
        }
        if !compact, let route = source.hiringRoute {
            StatusChip(text: route.title, systemImage: route.systemImage, color: .inkMuted)
        }
    }
}

/// Every source filed under a company: the valid ones, or the ones ruled out,
/// one list at a time, as a company's contacts are. A tap opens the source;
/// a swipe or a hold marks it invalid — for everyone, with a moment to undo.
struct CompanySourcesView: View {
    let companyID: String
    @Environment(JobStore.self) private var jobStore
    @Environment(\.openURL) private var openURL

    @State private var group = SourceGroup.valid
    @State private var searchText = ""
    @State private var editing: CompanySource?
    @State private var pendingDelete: CompanySource?

    private enum SourceGroup: Hashable { case valid, invalid }

    private var job: Job? { jobStore.company(id: companyID) }
    /// Nil until they've loaded.
    private var loaded: [CompanySource]? { jobStore.sources[companyID] }

    var body: some View {
        let all = loaded ?? []
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let matching = query.isEmpty ? all : all.filter { $0.matches(query) }
        let valid = matching.filter(\.isValid).sortedForDisplay()
        let invalid = matching.filter { !$0.isValid }.sortedForDisplay()
        let shown = (all.contains { !$0.isValid } && group == .invalid) ? invalid : valid
        let package = StatedPackage(all)

        List {
            Section {
                summary(package: package, total: all.count)
                    .cardRow(top: 8, bottom: 6)
                if all.contains(where: { !$0.isValid }) {
                    SegmentedSelector(segments: [
                        (.valid, "Valid"), (.invalid, "Invalid")
                    ], counts: [.valid: valid.count, .invalid: invalid.count], selection: $group)
                        .cardRow(top: 4, bottom: 6)
                }
            }
            Section {
                if loaded == nil {
                    LoadingRow().cardRow()
                } else if SupabaseAPI.sourcesTableMissing {
                    InlineEmptyState(title: "Sources need a database update",
                                     message: "Run the fresher-hiring migration from the README.")
                        .cardRow()
                } else if shown.isEmpty {
                    InlineEmptyState(title: !query.isEmpty ? "No results" : (group == .invalid ? "No invalid sources" : "No sources yet"))
                        .cardRow()
                } else {
                    ForEach(shown) { source in
                        row(source)
                    }
                }
            }
        }
        .cardList()
        .paperScreen()
        .animation(Theme.Motion.snappy, value: shown.map(\.id))
        .animation(nil, value: searchText)
        .pageTitle("Sources")
        .barSearch($searchText)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Source", systemImage: "plus") {
                    editing = CompanySource(companyID: companyID)
                }
                .tint(.ink)
                .disabled(SupabaseAPI.sourcesTableMissing)
            }
        }
        .refreshable { await jobStore.loadSources(companyID: companyID) }
        .task(id: companyID) { await jobStore.loadSources(companyID: companyID) }
        .sheet(item: $editing) { source in
            SourceEditorView(source: source)
        }
        .uniformDeleteAlert(
            item: $pendingDelete,
            title: { _ in "Delete this source?" },
            message: "Gone for good, for every user."
        ) { source in
            Task { await jobStore.deleteSources([source]) }
        }
        .undoBanner()
    }

    private func summary(package: StatedPackage, total: Int) -> some View {
        HStack(spacing: 12) {
            if let job {
                CompanyLogo(job: job, size: Theme.Avatar.small)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(package.headline ?? "No package stated")
                    .font(.display(20))
                    .foregroundStyle(package.isEmpty ? Color.inkFaint : Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(package.isEmpty
                     ? "\(total) source\(total == 1 ? "" : "s") on file"
                     : "Stated package, from \(package.sources.count) of \(total) source\(total == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundStyle(.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .panel()
    }

    @ViewBuilder
    private func row(_ source: CompanySource) -> some View {
        Button {
            if let link = source.link {
                openURL(link)
            } else {
                editing = source
            }
        } label: {
            SourceRowContent(source: source)
                .padding(12)
                .panelAccented(source.isValid ? nil : Color.inkFaint)
        }
        .buttonStyle(CardPress())
        .cardRow()
        .swipeActions(edge: .leading) {
            Button {
                Haptics.tap()
                Task { await jobStore.setSourceValidity([source], isValid: !source.isValid) }
            } label: {
                Label(source.isValid ? "Invalid" : "Valid",
                      systemImage: source.isValid ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            }
            .tint(source.isValid ? Color.statusInvalid : Color.statusDone)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Haptics.warning()
                pendingDelete = source
            } label: {
                Label("Delete", systemImage: "trash")
            }
            Button {
                editing = source
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.clay)
        }
        .contextMenu {
            if let link = source.link {
                Button { openURL(link) } label: { Label("Open Source", systemImage: "safari") }
            }
            if let proof = source.proofLink {
                Button { openURL(proof) } label: { Label("Open Snapshot", systemImage: "clock.arrow.circlepath") }
            }
            if let link = source.link {
                Button {
                    UIPasteboard.general.url = link
                    Haptics.success()
                } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            }
            Button { editing = source } label: { Label("Edit", systemImage: "pencil") }
            Button {
                Task { await jobStore.setSourceValidity([source], isValid: !source.isValid) }
            } label: {
                Label(source.isValid ? "Mark Invalid" : "Mark Valid",
                      systemImage: source.isValid ? "exclamationmark.triangle" : "checkmark.circle")
            }
            Divider()
            Button(role: .destructive) {
                Haptics.warning()
                pendingDelete = source
            } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

/// Add a source, or correct one: what it shows, where it was found, and the
/// package it states. Saved for every user.
struct SourceEditorView: View {
    let original: CompanySource
    @Environment(JobStore.self) private var jobStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: CompanySource
    @State private var url: String
    @State private var proofURL: String
    @State private var package: String
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var isSaving = false
    /// The package as first shown, so an untouched one is saved exactly as it was.
    private let initialPackage: String

    init(source: CompanySource) {
        original = source
        let package = source.packageLPA.map { $0.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) } ?? ""
        initialPackage = package
        _draft = State(initialValue: source)
        _url = State(initialValue: source.url ?? "")
        _proofURL = State(initialValue: source.proofURL ?? "")
        _package = State(initialValue: package)
        _hasDate = State(initialValue: source.date != nil)
        _date = State(initialValue: source.date ?? Date())
    }

    /// A link field left as it was keeps its exact text; a changed one is
    /// tidied ("stripe.com/jobs" → "https://stripe.com/jobs").
    private func link(_ text: String, was original: String?) -> String? {
        text == (original ?? "") ? original : CompanyLink.normalized(text)
    }

    private func isUnchanged(_ text: String, _ original: String?) -> Bool {
        text == (original ?? "")
    }

    private var isNew: Bool { original.id.isEmpty }

    /// The package typed, as a number; nil when empty or not one.
    private var packageValue: Double? {
        let text = package.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        return text.isEmpty ? nil : Double(text)
    }

    private var problems: [String] {
        var out: [String] = []
        if !isUnchanged(url, original.url), !url.trimmingCharacters(in: .whitespaces).isEmpty, CompanyLink.url(url) == nil {
            out.append("The link isn't a web address.")
        }
        if !isUnchanged(proofURL, original.proofURL), !proofURL.trimmingCharacters(in: .whitespaces).isEmpty,
           CompanyLink.url(proofURL) == nil {
            out.append("The snapshot link isn't a web address.")
        }
        if package != initialPackage, !package.trimmingCharacters(in: .whitespaces).isEmpty,
           packageValue == nil || packageValue! <= 0 || packageValue! > 500 {
            out.append("The package should be a number of lakhs a year, like 12 or 16.5.")
        }
        return out
    }

    /// The source as it would be saved.
    private var result: CompanySource {
        var s = draft
        s.url = link(url, was: original.url)
        s.proofURL = link(proofURL, was: original.proofURL)
        s.packageLPA = package == initialPackage ? original.packageLPA : packageValue
        if !hasDate {
            s.postedOn = nil
        } else if let old = original.date, Calendar.current.isDate(old, inSameDayAs: date) {
            s.postedOn = original.postedOn  // unchanged: a month-only date stays one
        } else {
            s.postedOn = PostedDate.string(from: date)
        }
        return s
    }

    var body: some View {
        NavigationStack {
            PaperForm {
                Section("What it shows") {
                    Picker("Route", selection: $draft.route) {
                        ForEach(HiringRoute.ordered) { route in
                            Text(route.title).tag(route.rawValue)
                        }
                        if HiringRoute(rawValue: draft.route) == nil {
                            Text(draft.route).tag(draft.route)
                        }
                    }
                    TextField("Role (e.g. SDE-1)", text: text(\.role))
                        .textInputAutocapitalization(.words)
                    TextField("Location", text: text(\.location))
                        .textInputAutocapitalization(.words)
                    TextField("Batch (e.g. 2025, 2026)", text: text(\.batch))
                        .keyboardType(.numbersAndPunctuation)
                }
                Section {
                    HStack {
                        Text("₹")
                            .foregroundStyle(.inkMuted)
                        TextField("Package", text: $package)
                            .keyboardType(.decimalPad)
                        Text("LPA")
                            .foregroundStyle(.inkMuted)
                    }
                    TextField("As written, if a range (e.g. ₹4–4.5L)", text: text(\.packageText))
                } header: {
                    Text("Stated package")
                }
                Section {
                    TextField("Link to the post or write-up", text: $url)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                    TextField("Where it was found (e.g. LinkedIn post)", text: text(\.sourceLabel))
                    Toggle("Date known", isOn: $hasDate.animation(Theme.Motion.snappy))
                    if hasDate {
                        DatePicker("Posted", selection: $date, in: ...Date(), displayedComponents: .date)
                    }
                    TextField("Snapshot link", text: $proofURL)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                } header: {
                    Text("Source")
                } footer: {
                    if !problems.isEmpty {
                        Text(problems.joined(separator: " "))
                            .foregroundStyle(Color.danger)
                    } else if let code = original.sourceCode, !code.isEmpty {
                        Text("From the Fresher Hiring Ledger. Your edits are kept if the ledger is imported again.")
                    }
                }
                if !isNew {
                    Section {
                        Button(original.isValid ? "Mark Invalid" : "Mark Valid",
                               systemImage: original.isValid ? "exclamationmark.triangle" : "checkmark.circle") {
                            Task {
                                await jobStore.setSourceValidity([original], isValid: !original.isValid)
                                dismiss()
                            }
                        }
                        .tint(original.isValid ? Color.statusInvalid : Color.statusDone)
                    } footer: {
                        Text("An invalid source stays on record but no longer counts, for every user.")
                    }
                }
            }
            .navigationTitle(isNew ? "New Source" : "Edit Source")
            .navigationBarTitleDisplayMode(.inline)
            .discardableEdits(result != original)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button(isNew ? "Add" : "Save") { save() }
                            .fontWeight(.semibold)
                            .disabled(!problems.isEmpty || result == original)
                    }
                }
            }
        }
    }

    /// A binding to one of the source's optional text fields, as plain text.
    private func text(_ key: WritableKeyPath<CompanySource, String?>) -> Binding<String> {
        Binding { draft[keyPath: key] ?? "" } set: { draft[keyPath: key] = $0 }
    }

    /// Closes only once the write lands; a failure keeps what was typed.
    private func save() {
        isSaving = true
        Task {
            let saved = await jobStore.saveSource(result)
            isSaving = false
            if saved {
                Haptics.success()
                dismiss()
            } else {
                Haptics.failure()
            }
        }
    }
}
