import Foundation

/// A company as the server lists it for the index: its name, and just enough
/// of its people to count them. Nothing sealed is fetched.
nonisolated struct CatalogRow: Decodable, Sendable {
    struct Person: Decodable, Sendable {
        let id: String
        let isValid: Bool?

        enum CodingKeys: String, CodingKey {
            case id
            case isValid = "is_valid"
        }
    }

    let id: String
    let name: String
    let sector: String?
    let people: [Person]

    enum CodingKeys: String, CodingKey {
        case id, name, sector
        case people = "recruiters"
    }
}

/// One line of the whole catalog, ready to draw. Every company has one from
/// the start, unlike `JobStore.allCompanies`, which is paged in fifty at a
/// time, so the A–Z slider can reach any of them at once.
nonisolated struct CatalogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let summary: String?
    let symbol: String
    let letter: String

    /// `rows` in the order the list shows them: A to Z, then the names that
    /// start with a digit or a sign.
    static func list(_ rows: [CatalogRow], replied: Set<String>) -> [CatalogEntry] {
        var seen = Set<String>()
        return rows.filter { seen.insert($0.id).inserted }
            .map { row in
                let valid = row.people.filter { $0.isValid ?? true }.count
                return CatalogEntry(id: row.id, name: row.name,
                                    summary: summary(people: valid,
                                                     replied: row.people.filter { replied.contains($0.id) }.count),
                                    symbol: CompanySymbol.name(sector: row.sector, company: row.name),
                                    letter: letter(of: row.name))
            }
            .sorted { a, b in
                if (a.letter == "#") != (b.letter == "#") { return b.letter == "#" }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// "12 people · 2 replied", or nothing with nobody on file.
    static func summary(people: Int, replied: Int) -> String? {
        guard people > 0 else { return nil }
        let count = people == 1 ? "1 person" : "\(people) people"
        return replied > 0 ? "\(count) · \(replied) replied" : count
    }

    /// Where a name files in an index: its first letter, accents dropped, or
    /// "#" when it doesn't start with one.
    static func letter(of name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespaces)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased().first,
              ("A"..."Z").contains(first) else { return "#" }
        return String(first)
    }
}
