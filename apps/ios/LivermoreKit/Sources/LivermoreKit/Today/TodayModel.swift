import Foundation
import LivermoreAPI

// Revamp C2: the arithmetic and rules behind the Today blocks, kept apart from
// the views so each can be tested.

public typealias TodayMove = Components.Schemas.MoveView
public typealias TodaySector = Components.Schemas.SectorView
public typealias TodayWeek = Components.Schemas.WeekView
public typealias SectorStocks = Components.Schemas.SectorStocksView
public typealias LargestCompany = Components.Schemas.CompanyView
public typealias LargestCompanies = Components.Schemas.LargestView

// MARK: - Tiles

/// How a stock's tile is drawn: its weight in the treemap, its colour step,
/// and whether its normal day is out of date.
public struct TileStyle: Equatable, Sendable {
    /// The least a tile weighs, so a quiet stock is still big enough to tap.
    public static let minimumWeight = 0.25

    public enum Direction: Equatable, Sendable { case up, down, flat }

    public let weight: Double
    public let direction: Direction
    /// 0 (no ratio), then 1 to 4: under 0.5, 0.5–1, 1–2, over 2 normal days.
    public let strength: Int
    /// The normal day is older than the market's last session: drawn at the
    /// minimum weight with a dashed border, whatever its ratio.
    public let isStale: Bool
    /// The normal day is under the floor (`TodayFloor`), so the move is not
    /// rated: the smallest tile, its plain move, no dashed border. Not
    /// missing data.
    public let isBelowFloor: Bool

    public init(move: TodayMove) {
        let below = move.rangeBelowFloor ?? false
        isBelowFloor = below
        let stale = (move.rangeBehind ?? false) && !below
        isStale = stale
        guard let ratio = move.ratio, ratio.isFinite else {
            weight = Self.minimumWeight
            direction = .flat
            strength = 0
            return
        }
        let size = abs(ratio)
        weight = stale ? Self.minimumWeight : max(size, Self.minimumWeight)
        direction = ratio > 0 ? .up : ratio < 0 ? .down : .flat
        strength = size < 0.5 ? 1 : size < 1 ? 2 : size < 2 ? 3 : 4
    }

    /// "1.4× a normal day".
    public static func ratioText(_ ratio: Double?) -> String? {
        guard let ratio, ratio.isFinite else { return nil }
        return String(format: "%.1f× a normal day", abs(ratio))
    }

    /// Under a tile whose normal day is under the floor: a fact about the
    /// stock, not a judgement of what kind of fund it is.
    public static let belowFloorText = "normal day under \(TodayFloor.percentText)"

    /// "1.4× a normal day", or "normal day under 0.10%"; nil when neither.
    public static func caption(_ move: TodayMove) -> String? {
        if move.rangeBelowFloor == true { return belowFloorText }
        return ratioText(move.ratio)
    }

    /// "ex-dividend, $0.40 a share; rated with it added back", or without
    /// the rating clause on a row that has no rating. The move shown is the
    /// price's own; only the rating adds the payout back.
    public static func exDividendText(_ move: TodayMove?) -> String? {
        guard let move, let amount = move.exDividend, amount > 0 else { return nil }
        let base = "ex-dividend, \(MoneyText.plain(amount)) a share"
        return move.ratio == nil ? base : base + "; rated with it added back"
    }
}

/// The smallest normal day a move is rated against. The backend's
/// `today_service.MIN_RANGE_PCT`; it decides, the phone only words it.
public enum TodayFloor {
    public static let fraction = 0.001
    public static let percentText = "0.10%"
}

/// The order of moves wherever the most unusual come first: rated moves by
/// how unusual (largest first), then those whose normal day is out of date,
/// then those under the floor, then those with no reading; by symbol within
/// each group after the first.
public enum TodayOrder {
    public static func rank(_ moves: [TodayMove]) -> [TodayMove] {
        func group(_ m: TodayMove) -> Int {
            let style = m.style
            if style.isBelowFloor { return 2 }
            guard let ratio = m.ratio, ratio.isFinite else { return 3 }
            return style.isStale ? 1 : 0
        }
        return moves.sorted { a, b in
            let (ga, gb) = (group(a), group(b))
            if ga != gb { return ga < gb }
            if ga == 0 {
                let (x, y) = (abs(a.ratio ?? 0), abs(b.ratio ?? 0))
                if x != y { return x > y }
            }
            return a.symbol < b.symbol
        }
    }
}

/// Which sector rows must carry their own date (R45, F1c). Each sector has its
/// own `as_of`; the section's footer names the newest of them. A sector whose
/// stored closes are behind shows a five-day figure, and weekly squares, for an
/// older window, so its row says which day it runs to. A sector in step with
/// the footer shows nothing extra.
public enum SectorFreshness {
    /// The newest `as_of` among the sectors that have one: the footer's date.
    public static func newest(_ sectors: [TodaySector]) -> String? {
        sectors.compactMap { day($0.asOf) }.max()
    }

    /// The sector's own day when it is earlier than the newest shown; nil when
    /// it is current, or has no date.
    public static func behind(_ sector: TodaySector, among sectors: [TodaySector]) -> String? {
        guard let own = day(sector.asOf), let newest = newest(sectors), own < newest else { return nil }
        return own
    }

    /// "to Dec 2", for the row.
    public static func marker(_ day: String) -> String? {
        MoveWording.day(day).map { "to \($0.formatted(Self.short))" }
    }

    /// "to December 2", for VoiceOver.
    public static func spoken(_ day: String) -> String? {
        MoveWording.day(day).map { "to \($0.formatted(Self.long))" }
    }

    /// The date part of an `as_of` ("2026-12-02", from a date or a timestamp).
    private static func day(_ asOf: String?) -> String? {
        guard let asOf, asOf.count >= 10 else { return nil }
        return String(asOf.prefix(10))
    }

    private static var short: Date.FormatStyle { style(.abbreviated) }
    private static var long: Date.FormatStyle { style(.wide) }
    private static func style(_ month: Date.FormatStyle.Symbol.Month) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime.month(month).day().locale(Locale(identifier: "en_US"))
        style.timeZone = Calendar.newYork.timeZone
        return style
    }
}

/// What a tile has room to say (F1, T6). Thresholds are in points at the
/// default text size and grow with it (`scale` is the reader's text size
/// relative to the default), so a tile that is roomy at the default size is
/// not assumed roomy at the largest. The move is never drawn below 10 pt: a
/// tile too small for it shows the symbol only, and the move stays reachable
/// from the tile's VoiceOver label, from the company page it opens, and from
/// "Show all".
public enum TileText: Equatable, Sendable {
    /// Symbol, move, and the "× a normal day" line under them.
    case full
    /// Symbol and move, one under the other.
    case symbolAndMove
    /// Symbol and move on one line (short and wide).
    case wide
    /// Symbol only.
    case symbolOnly

    public static func fitting(width: Double, height: Double, scale: Double = 1) -> TileText {
        let s = max(scale, 1)
        if width > 70 * s && height > 72 * s { return .full }
        if width >= 40 * s && height >= 34 * s { return .symbolAndMove }
        if width > 110 * s && height >= 22 * s { return .wide }
        return .symbolOnly
    }

    public var showsMove: Bool { self != .symbolOnly }
}

/// A squarified treemap (Bruls, Huizing and van Wijk, 2000): rectangles with
/// areas in proportion to the weights, as close to square as the order
/// allows, filling `bounds` exactly. The frame never grows with the count.
public enum TileLayout {
    public struct Rect: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
        public var area: Double { width * height }
    }

    /// One rectangle per weight, in the same order as the weights.
    public static func squarify(_ weights: [Double], in bounds: Rect) -> [Rect] {
        guard !weights.isEmpty, bounds.width > 0, bounds.height > 0 else { return [] }
        let total = weights.reduce(0) { $0 + max($1, 0) }
        guard total > 0 else { return weights.map { _ in Rect(x: bounds.x, y: bounds.y, width: 0, height: 0) } }
        let scale = bounds.area / total
        // Lay out largest first, then put the results back in input order.
        let order = weights.indices.sorted { weights[$0] > weights[$1] }
        let areas = order.map { max(weights[$0], 0) * scale }
        var placed = [Rect](repeating: Rect(x: 0, y: 0, width: 0, height: 0), count: weights.count)

        var free = bounds
        var row: [Int] = []          // positions in `order`
        var index = 0

        func worst(_ positions: [Int], side: Double) -> Double {
            let sum = positions.reduce(0) { $0 + areas[$1] }
            guard sum > 0, side > 0 else { return .infinity }
            let largest = positions.map { areas[$0] }.max() ?? 0
            let smallest = positions.map { areas[$0] }.min() ?? 0
            let s2 = side * side, sum2 = sum * sum
            return max(s2 * largest / sum2, sum2 / (s2 * max(smallest, .leastNonzeroMagnitude)))
        }

        func layRow(_ positions: [Int]) {
            let sum = positions.reduce(0) { $0 + areas[$1] }
            guard sum > 0 else { return }
            if free.width >= free.height {
                // A column on the left.
                let width = sum / free.height
                var y = free.y
                for p in positions {
                    let h = areas[p] / width
                    placed[order[p]] = Rect(x: free.x, y: y, width: width, height: h)
                    y += h
                }
                free = Rect(x: free.x + width, y: free.y, width: max(free.width - width, 0), height: free.height)
            } else {
                // A row along the top.
                let height = sum / free.width
                var x = free.x
                for p in positions {
                    let w = areas[p] / height
                    placed[order[p]] = Rect(x: x, y: free.y, width: w, height: height)
                    x += w
                }
                free = Rect(x: free.x, y: free.y + height, width: free.width, height: max(free.height - height, 0))
            }
        }

        while index < areas.count {
            let side = min(free.width, free.height)
            if row.isEmpty || worst(row + [index], side: side) <= worst(row, side: side) {
                row.append(index)
                index += 1
            } else {
                layRow(row)
                row = []
            }
        }
        if !row.isEmpty { layRow(row) }
        return placed
    }
}

// MARK: - Which session

public enum MoveWording {
    /// "Today's move" while a session is under way; otherwise the session the
    /// prices are from: "Friday's move", or "Dec 4's move" when more than six
    /// days old.
    public static func label(marketOpen: Bool, sessionDate: String?, now: Date = .now) -> String {
        if marketOpen { return "Today's move" }
        guard let day = sessionDate.flatMap(Self.day) else { return "Last session's move" }
        return "\(Self.name(of: day, now: now))'s move"
    }

    /// "Prices from the close on Friday, Dec 4", or "Prices from the session under way".
    public static func header(marketOpen: Bool, sessionDate: String?, now: Date = .now) -> String {
        if marketOpen { return "Prices from the session under way, about 15 minutes behind" }
        guard let day = sessionDate.flatMap(Self.day) else { return "Prices from the last session" }
        return "Prices from the close on \(day.formatted(Self.dayStyle))"
    }

    static func name(of day: Date, now: Date) -> String {
        let ny = Calendar.newYork
        let days = ny.dateComponents([.day], from: ny.startOfDay(for: day), to: ny.startOfDay(for: now)).day ?? 0
        if days == 0 { return "Today" }
        if days > 6 { return day.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))) }
        return day.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_US")))
    }

    static let dayStyle = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        .locale(Locale(identifier: "en_US"))

    /// "2026-12-04" as noon New York time: the same calendar day wherever
    /// the phone is within eleven hours of New York, so it prints as that day.
    public static func day(_ iso: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.newYork
        formatter.timeZone = Calendar.newYork.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: String(iso.prefix(10)) + " 12:00")
    }
}

extension Calendar {
    static let newYork: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }()
}

// MARK: - The user's list

public enum TodayList {
    /// Symbols per /api/today/moves request, and the most the block shows.
    public static let perRequest = 50
    public static let most = 100

    /// The user's stocks, most recently added first (watchlist order, then
    /// holdings), without repeats, capped at `most`. `total` says how many
    /// there were before the cap.
    public static func combine(watchlist: [String], holdings: [String]) -> (symbols: [String], total: Int) {
        var seen = Set<String>()
        var all: [String] = []
        for symbol in watchlist + holdings {
            let s = symbol.uppercased()
            if seen.insert(s).inserted { all.append(s) }
        }
        return (Array(all.prefix(most)), all.count)
    }

    /// Requests of at most `perRequest` symbols.
    public static func chunks(_ symbols: [String]) -> [[String]] {
        stride(from: 0, to: symbols.count, by: perRequest).map { Array(symbols[$0..<min($0 + perRequest, symbols.count)]) }
    }
}

// MARK: - Reading a screenshot of the iPhone Stocks list

/// Turns the text read from a screenshot into ticker candidates. The reading
/// itself (Vision, on the phone) is in the app; this is the rule for what
/// counts, so it can be tested on fixture text.
///
/// Vision returns separate pieces of text with their positions. A row of the
/// Stocks list is a ticker on the left (its company name under it) and a
/// price on the right, at the same height, so pieces are grouped into rows by
/// height and read left to right.
public enum ScreenshotTickers {
    /// One piece of recognised text. `top` and `left` are its top-left corner
    /// as fractions of the image, 0 at the top and at the left; `height` its
    /// height as a fraction of the image.
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let top: Double
        public let left: Double
        public let height: Double
        public init(text: String, top: Double, left: Double, height: Double = 0.02) {
            self.text = text
            self.top = top
            self.left = left
            self.height = height
        }
    }

    /// The status bar and the title live here; nothing in it counts.
    public static let topStrip = 0.08

    private static let ticker = #"^[A-Z]{1,5}(\.[A-Z])?$"#
    private static let price = #"^\$?([0-9]{1,3}(,[0-9]{3})+|[0-9]+)\.[0-9]{1,4}$"#

    /// A ticker counts only when it is the leftmost piece of a row below the
    /// top strip and a price-like number (digits with a decimal point) is to
    /// its right on the same row. "9:41 AM" has no price beside it and is in
    /// the top strip, so AM never counts; a header like "Watchlist" is not
    /// ticker-shaped. In order down the image, without repeats.
    public static func candidates(_ pieces: [Piece]) -> [String] {
        read(pieces).tickers
    }

    /// What a screenshot gave: tickers that count, and the rows with a price
    /// whose ticker could not be read, named by the company line under them.
    public struct Reading: Equatable, Sendable {
        public var tickers: [String] = []
        /// Vision returns no text for some tickers (a lone letter such as A,
        /// Agilent): the row is named here and nothing is guessed for it.
        public var unread: [String] = []
    }

    public static func read(_ pieces: [Piece]) -> Reading {
        let below = pieces.filter { $0.top >= topStrip }.sorted { $0.top < $1.top }
        var rows: [[Piece]] = []
        for piece in below {
            if let last = rows.last?.first, abs(piece.top - last.top) <= max(last.height, piece.height) * 0.6 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        rows = rows.map { $0.sorted { $0.left < $1.left } }

        func isPrice(_ piece: Piece) -> Bool {
            piece.text.split(separator: " ").contains { String($0).range(of: price, options: .regularExpression) != nil }
        }

        var out = Reading()
        for (index, row) in rows.enumerated() {
            guard let first = row.first else { continue }
            let word = first.text.trimmingCharacters(in: .whitespaces)
            if word.range(of: ticker, options: .regularExpression) != nil {
                if row.dropFirst().contains(where: isPrice), !out.tickers.contains(word) { out.tickers.append(word) }
            } else if isPrice(first), first.left > 0.5 {
                // A price on the right with nothing read to its left: the
                // ticker was not read. Name the row by the line under it.
                if index + 1 < rows.count, let name = rows[index + 1].first, name.left < 0.5 {
                    out.unread.append(name.text.trimmingCharacters(in: .whitespaces))
                } else {
                    out.unread.append("a row priced \(first.text)")
                }
            }
        }
        return out
    }
}

#if canImport(Vision)
import CoreGraphics
import ImageIO
import Vision

/// Reads a picture with Apple's Vision text recognition, on the device. Pieces
/// with their top-left corners as fractions of the image (Vision's origin is
/// bottom-left). Nothing leaves the device.
public enum ScreenshotReader {
    public static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func pieces(in image: CGImage) async -> [ScreenshotTickers.Piece] {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let pieces = observations.compactMap { obs -> ScreenshotTickers.Piece? in
                    guard let text = obs.topCandidates(1).first?.string else { return nil }
                    let box = obs.boundingBox
                    return .init(text: text, top: 1 - box.maxY, left: box.minX, height: box.height)
                }
                continuation.resume(returning: pieces)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                continuation.resume(returning: [])
            }
        }
    }
}
#endif

// MARK: - Method and source

extension MethodNote {
    public static let unusualToday = MethodNote(
        term: "Unusual today",
        meaning: "How far a stock's move is from its own normal day. 1× is an ordinary day for that stock; 2× is twice as far as usual.",
        method: "The session's % move (the price against the previous close) ÷ the average daily range as a share of the last close. The average daily range is the plain average of the true ranges of the last 14 completed sessions; a session under way is never in it. A true range is the day's high minus its low, or the gap from the previous close when that is wider. A stock whose average daily range is under 0.10% of its price is not rated: its move is shown, and it is listed after the rated ones. On a session the stock went ex-dividend, once that session's prices are stored, the rating is measured with the dividend added back; the move shown is still the price's own. During the session itself the dividend is not known, so the rating is not adjusted.",
        source: "True range: J. Welles Wilder Jr., New Concepts in Technical Trading Systems (Trend Research, 1978). The plain 14-session average over completed days, and the ratio, are Livermore's own."
    )

    public static let moneyFlow = MethodNote(
        term: "Where money moved",
        meaning: "Whether each sector's fund tended to close near the top or the bottom of its daily ranges, weighted by volume, week by week: buying pressure against selling pressure.",
        method: "Chaikin Money Flow over each week's sessions: the sum of ((close − low) − (high − close)) ÷ (high − low) × volume, divided by the sum of volume. It runs from −1 to +1: above zero, more of the volume traded as prices closed near the day's high (money in); below zero, near the low (money out). It is a reading of price and volume, not a count of dollars moving in or out.",
        source: "Chaikin Money Flow, developed by Marc Chaikin. Reading each sector through its SPDR sector fund, and in weekly periods, is Livermore's own choice."
    )
}
