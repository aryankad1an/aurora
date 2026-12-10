import Foundation

/// The SF Symbol that stands for a company: what its sector says it does, or
/// else what its name does. A company neither says anything about is a building.
nonisolated enum CompanySymbol {
    static let fallback = "building.2.fill"

    static func name(sector: String?, company: String) -> String {
        if let sector = sector?.lowercased(), !sector.isEmpty,
           let match = bySector.first(where: { entry in entry.words.contains { sector.contains($0) } }) {
            return match.symbol
        }
        let words = Set(company.lowercased().split { !$0.isLetter }.map(String.init))
        return byName.first { !$0.words.isDisjoint(with: words) }?.symbol ?? fallback
    }

    /// Looked for anywhere in the sector. The first match wins, so the
    /// narrower ones come first: "Fintech" before anything with "tech".
    private static let bySector: [(words: [String], symbol: String)] = [
        (["quant", "trading"], "chart.line.uptrend.xyaxis"),
        (["fintech", "payment"], "creditcard.fill"),
        (["insur"], "umbrella.fill"),
        (["bank", "financ"], "building.columns.fill"),
        (["health", "life science", "pharma", "biotech"], "cross.case.fill"),
        (["educat", "edtech"], "graduationcap.fill"),
        (["gaming", "games"], "gamecontroller.fill"),
        (["automotive", "mobility"], "car.fill"),
        (["aerospace", "defense", "aviation"], "airplane"),
        (["logistic", "e-commerce", "ecommerce"], "shippingbox.fill"),
        (["energy", "utilities"], "bolt.fill"),
        (["staffing", "hr services", "recruit"], "person.3.fill"),
        (["telecom"], "antenna.radiowaves.left.and.right"),
        (["semiconductor", "hardware"], "cpu.fill"),
        (["chemical", "materials"], "flask.fill"),
        (["construction", "real estate"], "hammer.fill"),
        (["legal"], "scalemass.fill"),
        (["security"], "lock.shield.fill"),
        (["media", "publishing"], "newspaper.fill"),
        (["public sector", "government"], "flag.fill"),
        (["internet", "consumer products"], "apps.iphone"),
        (["consumer", "retail"], "basket.fill"),
        (["manufactur", "industrial", "robotic"], "gearshape.2.fill"),
        (["consult", "it services"], "briefcase.fill"),
        (["engineering"], "wrench.and.screwdriver.fill"),
        (["product companies"], "cube.fill"),
        (["global technology"], "globe"),
        (["cloud", "infrastructure"], "cloud.fill"),
        (["data", "analytics"], "chart.bar.fill"),
        (["software", "information technology"], "chevron.left.forwardslash.chevron.right")
    ]

    /// Matched against whole words of the name, so "Aim" isn't an AI company.
    private static let byName: [(words: Set<String>, symbol: String)] = [
        (["university", "college", "institute", "school", "academy", "education", "iit", "iiit", "iim", "nit"],
         "graduationcap.fill"),
        (["health", "healthcare", "medical", "medicine", "pharma", "pharmaceuticals", "lifesciences",
          "bio", "biotech", "hospital", "hospitals", "clinic", "therapeutics"], "cross.case.fill"),
        (["bank", "banking"], "building.columns.fill"),
        (["insurance", "assurance"], "umbrella.fill"),
        (["capital", "trading", "securities", "investments", "ventures", "exchange", "markets", "wealth"],
         "chart.line.uptrend.xyaxis"),
        (["payments", "pay", "finance", "financial", "fintech", "credit"], "creditcard.fill"),
        (["games", "gaming"], "gamecontroller.fill"),
        (["security", "cyber", "cybersecurity"], "lock.shield.fill"),
        (["analytics", "data"], "chart.bar.fill"),
        (["energy", "power", "solar", "electric", "electrical"], "bolt.fill"),
        (["logistics", "freight", "shipping", "express", "supply"], "shippingbox.fill"),
        (["motors", "motor", "auto", "automotive", "mobility", "vehicles"], "car.fill"),
        (["airlines", "airways", "aerospace", "aviation", "space"], "airplane"),
        (["foods", "food", "kitchen", "restaurants", "beverages"], "fork.knife"),
        (["hotel", "hotels", "travel", "trips", "holidays"], "suitcase.fill"),
        (["retail", "fashion", "store", "stores", "apparel"], "bag.fill"),
        (["realty", "properties", "homes", "estate"], "house.fill"),
        (["construction", "cement", "infra", "builders"], "hammer.fill"),
        (["semiconductor", "semiconductors", "electronics", "microsystems"], "cpu.fill"),
        (["materials", "chemicals", "chemical", "scientific"], "flask.fill"),
        (["telecom", "communications", "wireless"], "antenna.radiowaves.left.and.right"),
        (["media", "entertainment", "films", "pictures", "studios"], "play.rectangle.fill"),
        (["foundation", "trust", "charity"], "heart.fill"),
        (["ai", "intelligence"], "sparkles"),
        (["cloud"], "cloud.fill"),
        (["automation", "robotics", "industries", "manufacturing"], "gearshape.2.fill"),
        (["consulting", "consultancy", "consultants", "associates", "partners", "advisory"], "briefcase.fill"),
        (["software", "technologies", "technology", "tech", "infotech", "systems", "digital", "labs",
          "computing", "softwares"], "chevron.left.forwardslash.chevron.right")
    ]
}
