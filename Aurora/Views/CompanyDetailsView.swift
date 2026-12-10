import SwiftUI

/// The rest of what's on file about a company: its names and domains, where
/// to apply and what it pays. Its people, your line for it and the replies are a
/// step back, in `CompanyContactsView`.
struct CompanyDetailsView: View {
    let companyID: String

    @Environment(JobStore.self) private var jobStore

    @State private var editingCompany: Job?
    /// True until the first attempt to fetch a company that isn't in memory has
    /// finished, so the screen shows a spinner rather than "not found" meanwhile.
    @State private var isResolving = true
    @State private var showingSources = false
    @State private var newSource: CompanySource?

    private var job: Job? { jobStore.company(id: companyID) }

    var body: some View {
        Group {
            if let job {
                ScrollView {
                    VStack(spacing: 10) { cards(job) }
                        .padding(.horizontal, Theme.Space.gutter)
                        .padding(.vertical, 8)
                }
                .refreshable { await jobStore.load() }
            } else if jobStore.isLoading || isResolving {
                LoadingState()
            } else {
                EmptyScreen(title: "Company not found")
            }
        }
        .paperScreen()
        .pageTitle(job?.company ?? "")
        .toolbar {
            if let job {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit", systemImage: "pencil") { editingCompany = job }
                        .tint(.ink)
                }
            }
        }
        .companyEditor(for: $editingCompany)
        .navigationDestination(isPresented: $showingSources) {
            CompanySourcesView(companyID: companyID)
        }
        .sheet(item: $newSource) { source in
            SourceEditorView(source: source)
        }
        .task(id: companyID) {
            // The sources and links come from their own tables, so they load alongside.
            async let sources: Void = jobStore.loadSources(companyID: companyID)
            async let links: Void = jobStore.loadCompanyLinks(companyID: companyID)
            await jobStore.loadCompanyIfNeeded(id: companyID)
            isResolving = false
            await sources
            await links
        }
    }

    @ViewBuilder
    private func cards(_ job: Job) -> some View {
        header(job)

        // Hidden until the database has the columns to hold it.
        if !SupabaseAPI.fresherColumnsMissing {
            let sources = jobStore.sources[job.id]
            HiringPanel(job: job, sources: sources,
                        socialLinks: jobStore.companyLinks[job.id]?.links,
                        onShowSources: { showingSources = true })
            if !SupabaseAPI.sourcesTableMissing && (job.isFresher || !(sources ?? []).isEmpty) {
                SourcesPreview(sources: sources,
                               onShowAll: { showingSources = true },
                               onAdd: { newSource = CompanySource(companyID: job.id) })
            }
        }
    }

    private func header(_ job: Job) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                CompanyLogo(job: job, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.company)
                        .displayFont(22)
                        .foregroundStyle(.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    if let sector = job.sector, !sector.isEmpty {
                        Text(sector)
                            .font(.subheadline)
                            .foregroundStyle(.inkMuted)
                            .lineLimit(2)
                    }
                    if !job.alsoKnownAs.isEmpty {
                        // Its brands and other names, so the company that
                        // came up for "Blinkit" says why it's Eternal.
                        Text("Also \(job.alsoKnownAs.formatted(.list(type: .and)))")
                            .font(.footnote)
                            .foregroundStyle(.inkFaint)
                            .lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            let domains = job.allDomains
            if job.isFresher || !domains.isEmpty {
                WrappingHStack(spacing: 6, lineSpacing: 6) {
                    if job.isFresher {
                        TagChip(text: job.isOpenNow ? "Hiring freshers now" : "Hires freshers",
                                tint: job.isOpenNow ? .statusDone : .slate)
                    }
                    // A domain only seen on contacts' addresses opens the
                    // editor, where it's a one-tap add.
                    ForEach(domains, id: \.self) { domain in
                        let listed = job.domains.contains(domain)
                        DomainChip(domain: domain, listed: listed)
                            .onTapGesture { if !listed { editingCompany = job } }
                            .accessibilityAddTraits(listed ? [] : .isButton)
                    }
                }
            }

            OutreachStats(job: job)
        }
        .padding(16)
        .panel(radius: Theme.Radius.hero)
    }
}
