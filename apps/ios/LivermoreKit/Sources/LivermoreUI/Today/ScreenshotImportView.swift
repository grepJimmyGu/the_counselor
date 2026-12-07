import LivermoreKit
import PhotosUI
import SwiftUI

/// Adds stocks from a screenshot of the iPhone Stocks list (revamp C2, R6).
///
/// The picture is read on this phone by Apple's Vision text recognition and
/// then discarded; it is never uploaded. Only the ticker candidates are
/// looked up, through the live-quote route, in chunks of 50. Nothing is added
/// until the user confirms.
struct ScreenshotImportView: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var item: PhotosPickerItem?
    @State private var phase: Phase = .choosing
    @State private var found: [Found] = []
    @State private var unread: [String] = []
    @State private var chosen: Set<String> = []

    enum Phase: Equatable {
        case choosing, reading, checking, confirming
        case failed(String)
    }

    struct Found: Identifiable, Equatable {
        let symbol: String
        let name: String?
        let price: Double?
        var id: String { symbol }
        var recognised: Bool { price != nil }
    }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    Section {
                        Text("Read on this phone. Only the tickers are looked up.")
                            .font(.footnote).foregroundStyle(.inkSecondary)
                            .accessibilityIdentifier("import-privacy")
                    }
                    switch phase {
                    case .choosing:
                        Section {
                            PhotosPicker(selection: $item, matching: .screenshots) {
                                Label("Choose a screenshot of the Stocks app", systemImage: "photo.on.rectangle")
                            }
                        } footer: {
                            Group {
                                Text("Take a screenshot of your watchlist in Apple's Stocks app, then choose it here. Tickers with a price beside them are read.")
                            }
                            .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
                        }
                    case .reading, .checking:
                        Section {
                            HStack {
                                ProgressView()
                                Text(phase == .reading ? "Reading the picture…" : "Looking up \(found.count) tickers…")
                                    .foregroundStyle(.inkSecondary)
                            }
                        }
                    case .confirming:
                        confirmList
                    case .failed(let message):
                        Section {
                            Text(message).foregroundStyle(.inkSecondary)
                            PhotosPicker(selection: $item, matching: .screenshots) { Text("Choose another screenshot") }
                        }
                    }
                }
                // Rows on the app's own surface, the sheet on its canvas (F1, K12).
                .listRowBackground(Color.surface)
            }
            .screenBackground()
            .navigationTitle("From a screenshot")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if phase == .confirming {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add \(chosen.count)") { add() }
                            .disabled(chosen.isEmpty)
                            .accessibilityIdentifier("import-add")
                    }
                }
            }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    guard let data = try? await new.loadTransferable(type: Data.self) else {
                        phase = .failed("Couldn't open that picture.")
                        return
                    }
                    await read(data)
                }
            }
            #if DEBUG
            // `-demoImportImage <path>`: read that file through the same path
            // the picker feeds (Vision, rows, lookup, confirm list). Only the
            // picker is skipped. Debug builds only.
            .task {
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-demoImportImage"), i + 1 < args.count,
                   let data = FileManager.default.contents(atPath: args[i + 1]) {
                    await read(data)
                }
            }
            #endif
        }
    }

    @ViewBuilder private var confirmList: some View {
        let recognised = found.filter(\.recognised)
        let unknown = found.filter { !$0.recognised }
        Section {
            if recognised.isEmpty {
                Text("No tickers with a price were found in this picture.").foregroundStyle(.inkSecondary)
            }
            ForEach(recognised) { stock in
                Toggle(isOn: Binding(
                    get: { chosen.contains(stock.symbol) },
                    set: { on in if on { chosen.insert(stock.symbol) } else { chosen.remove(stock.symbol) } }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(stock.symbol).font(.headline.monospaced())
                            if session.watchlist.contains(stock.symbol) {
                                Text("already on your list").font(.caption).foregroundStyle(.inkSecondary)
                            }
                        }
                        Text([stock.name, stock.price.map(Fmt.price)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.inkSecondary)
                    }
                }
            }
        } header: {
            Group {
                Text("Found \(recognised.count)")
            }
            .sectionByline() // F4: a section header is a byline
        }
        if !unread.isEmpty {
            Section {
                ForEach(unread, id: \.self) { name in
                    Text(name).foregroundStyle(.inkSecondary)
                }
            } header: {
                Group {
                    Text("Couldn't read the ticker — not added")
                }
                .sectionByline() // F4: a section header is a byline
            } footer: {
                Group {
                    Text("These rows had a price but no ticker the phone could read (a one-letter ticker is often missed). Search for them to add them.")
                }
                .foregroundStyle(.inkSecondary) // F1, K1: the system grey was 3.36 : 1
            }
        }
        if !unknown.isEmpty {
            Section {
                ForEach(unknown) { stock in
                    Text(stock.symbol).font(.body.monospaced()).foregroundStyle(.inkSecondary)
                }
            } header: {
                Group {
                    Text("Not found — not added").sectionByline() // F4
                }
                .sectionByline() // F4: a section header is a byline
            }
        }
    }

    // MARK: Reading

    private func read(_ data: Data) async {
        phase = .reading
        guard let image = ScreenshotReader.image(from: data) else {
            phase = .failed("Couldn't open that picture.")
            return
        }
        let reading = ScreenshotTickers.read(await ScreenshotReader.pieces(in: image))
        let symbols = reading.tickers
        unread = reading.unread
        guard !symbols.isEmpty else {
            phase = .failed("No tickers with a price beside them were found. Choose a screenshot of the Stocks list.")
            return
        }
        found = symbols.map { Found(symbol: $0, name: nil, price: nil) }
        phase = .checking
        var quotes: [String: LiveQuote] = [:]
        for chunk in TodayList.chunks(symbols) {
            if let got = try? await session.research.quotes(chunk) { quotes.merge(got) { _, new in new } }
        }
        found = symbols.map { Found(symbol: $0, name: quotes[$0]?.name, price: quotes[$0]?.price) }
        chosen = Set(found.filter { $0.recognised && !session.watchlist.contains($0.symbol) }.map(\.symbol))
        phase = .confirming
    }

    private func add() {
        let entries = found.filter { chosen.contains($0.symbol) }
            .map { Watchlist.Entry(symbol: $0.symbol, name: $0.name ?? $0.symbol) }
        session.watchlist.add(entries)
        dismiss()
    }
}
