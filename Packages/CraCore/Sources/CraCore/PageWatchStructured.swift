import Foundation

/// The price and availability a page states for machines (schema.org offers in JSON-LD or microdata, OpenGraph product
/// tags), as lines Notify Me watches with the page's text: "Price: 279.99 USD", "Availability: In stock". A shop's
/// visible price sits among crossed-out prices, "from" prices, a basket total and other items' prices, and the model
/// has to pick the right one; this one is the shop's own statement and changes when the price does.
///
/// Only a page that states one price says it: a listing with an offer per item has no price of its own. The same for
/// availability. The values are page data like any other line, and go to the model inside the same fences.
public enum PageWatchStructured {
    /// The meta names and microdata properties the page script collects (`PageWatchContent.script`), lowercased.
    public static let metaNames = ["product:price:amount", "product:price:currency", "og:price:amount", "og:price:currency",
                                   "product:availability", "og:availability"]
    static let microdataPrefix = "itemprop:"

    /// A JSON-LD document nested deeper, or with more values, than this is read as far as that.
    static let maximumDepth = 12
    static let maximumNodes = 5000

    struct Offer: Equatable {
        var price: String?
        var currency: String?
        var availability: String?
    }

    /// - Parameters:
    ///   - jsonLD: the text of each `<script type="application/ld+json">`.
    ///   - meta: name and value of each meta tag in `metaNames`, and of each microdata `price`, `priceCurrency` and
    ///     `availability` as "itemprop:price" and so on.
    public static func lines(jsonLD: [String], meta: [(name: String, value: String)]) -> [String] {
        var offers: [Offer] = []
        var budget = maximumNodes
        for text in jsonLD {
            guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else { continue }
            collect(value, depth: 0, budget: &budget, into: &offers)
        }
        var price = single(offers.compactMap { o in o.price.map { Price(amount: $0, currency: o.currency) } })
        var availability = single(offers.compactMap(\.availability))
        // The tags only where JSON-LD is silent: a page that has both states the same thing twice.
        func values(_ names: String...) -> [String] {
            meta.filter { names.contains($0.name.lowercased()) }.map { PageWatch.oneLine($0.value) }.filter { !$0.isEmpty }
        }
        if price == nil {
            let amounts = values("product:price:amount", "og:price:amount", microdataPrefix + "price").compactMap(amount)
            let currencies = values("product:price:currency", "og:price:currency", microdataPrefix + "pricecurrency").compactMap(Self.currency)
            let currency = single(currencies)
            if currencies.isEmpty || currency != nil {
                price = single(amounts.map { Price(amount: $0, currency: currency) })
            }
        }
        if availability == nil {
            availability = single(values("product:availability", "og:availability", microdataPrefix + "availability").compactMap(Self.availability))
        }
        var lines: [String] = []
        if let price { lines.append("Price: " + price.amount + (price.currency.map { " " + $0 } ?? "")) }
        if let availability { lines.append("Availability: " + availability) }
        return lines
    }

    struct Price: Equatable {
        var amount: String
        var currency: String?
    }

    /// The one value all of `values` agree on, or nil when there are none or they differ.
    static func single<T: Equatable>(_ values: [T]) -> T? {
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    static func single(_ prices: [Price]) -> Price? {
        // "279.99" and "279.990" are one price; a currency stated on one offer only is still its currency, while
        // stated currencies that disagree reject the price.
        guard let first = prices.first, let value = PageWatchAmount.value(first.amount),
              prices.allSatisfy({ PageWatchAmount.value($0.amount) == value }) else { return nil }
        let currencies = prices.compactMap(\.currency)
        let currency = single(currencies)
        guard currencies.isEmpty || currency != nil else { return nil }
        return Price(amount: first.amount, currency: currency)
    }

    private static func collect(_ value: Any, depth: Int, budget: inout Int, into offers: inout [Offer]) {
        budget -= 1
        guard depth <= maximumDepth, budget > 0 else { return }
        if let list = value as? [Any] {
            for item in list { collect(item, depth: depth + 1, budget: &budget, into: &offers) }
        } else if let object = value as? [String: Any] {
            if isOffer(object), let offer = offer(object) { offers.append(offer) }
            // Sorted, so a document read as far as the budget is read the same way every time.
            for key in object.keys.sorted() { collect(object[key]!, depth: depth + 1, budget: &budget, into: &offers) }
        }
    }

    static func isOffer(_ object: [String: Any]) -> Bool {
        let types = (object["@type"] as? [Any]) ?? [object["@type"] as Any]
        return types.contains { type in
            guard let name = (type as? String)?.split(separator: "/").last.map(String.init) else { return false }
            return name == "Offer" || name == "AggregateOffer"
        }
    }

    static func offer(_ object: [String: Any]) -> Offer? {
        // An AggregateOffer's lowest price is the page's "from" price.
        var price = amount(object["price"]) ?? amount(object["lowPrice"])
        var currency = (object["priceCurrency"] as? String).flatMap(Self.currency)
        let specifications = (object["priceSpecification"] as? [Any]) ?? [object["priceSpecification"] as Any]
        if price == nil, let specification = specifications.first as? [String: Any] {
            price = amount(specification["price"])
            currency = currency ?? (specification["priceCurrency"] as? String).flatMap(Self.currency)
        }
        let availability = (object["availability"] as? String).flatMap(Self.availability)
        guard price != nil || availability != nil else { return nil }
        return Offer(price: price, currency: currency, availability: availability)
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// A price as JSON has it, a number or a string, when it reads as one amount.
    static func amount(_ value: Any?) -> String? {
        let text: String
        switch value {
        // JSON's true and false are NSNumbers too.
        case let number as NSNumber:
            guard let formatted = format(number) else { return nil }
            text = formatted
        case let string as String:
            let line = PageWatch.oneLine(string)
            guard !line.isEmpty, line.count <= 32, let normalized = normalizeScientificString(line) else { return nil }
            text = normalized
        default: return nil
        }
        guard !text.isEmpty, text.count <= 32, PageWatchAmount.value(text) != nil else { return nil }
        return text
    }

    /// Formats a finite, non-boolean JSON number without scientific notation, so `PageWatchAmount.value` reads the
    /// whole value instead of stopping at `e`.
    private static func format(_ number: NSNumber) -> String? {
        guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let decimal: Decimal
        if number is NSDecimalNumber || !CFNumberIsFloatType(number) {
            decimal = number.decimalValue
        } else {
            let double = number.doubleValue
            guard double.isFinite, let parsed = Decimal(string: String(double), locale: posixLocale) else { return nil }
            decimal = parsed
        }
        guard !decimal.isNaN else { return nil }
        return decimal.description
    }

    /// Expands a standalone scientific-notation string ("5e-05" -> "0.00005") and rejects strings containing an
    /// embedded exponent that `PageWatchAmount.value` would misread by stopping at `e`.
    private static func normalizeScientificString(_ text: String) -> String? {
        guard text.range(of: #"[0-9][eE][+-]?[0-9]"#, options: .regularExpression) != nil else { return text }
        guard text.range(of: #"^[+-]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)[eE][+-]?[0-9]+$"#, options: .regularExpression) != nil,
              let decimal = Decimal(string: text, locale: posixLocale), !decimal.isNaN else { return nil }
        return decimal.description
    }

    /// "usd" as "USD"; anything that isn't a short run of letters is no currency.
    static func currency(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard (1...8).contains(code.count), code.allSatisfy(\.isLetter) else { return nil }
        return code
    }

    /// schema.org's availability ("https://schema.org/InStock", "InStock") and the tags' ("instock", "out of stock",
    /// "oos") in words; one that isn't known is left out rather than shown as an address.
    static func availability(_ text: String) -> String? {
        let last = text.split(whereSeparator: { $0 == "/" || $0 == "#" }).last.map(String.init) ?? text
        let key = last.lowercased().filter { $0.isLetter }
        return availabilities[key]
    }

    static let availabilities: [String: String] = [
        "instock": "In stock", "available": "In stock", "outofstock": "Out of stock", "oos": "Out of stock",
        "soldout": "Sold out", "preorder": "Available for pre-order", "presale": "Available for pre-sale",
        "backorder": "On backorder", "availablefororder": "On backorder", "limitedavailability": "Limited availability",
        "discontinued": "Discontinued", "instoreonly": "In store only", "onlineonly": "Online only",
    ]
}
