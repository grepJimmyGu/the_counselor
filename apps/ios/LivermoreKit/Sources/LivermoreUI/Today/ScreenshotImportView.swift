import ImageIO
import LivermoreKit
import PhotosUI
import SwiftUI
import Vision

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
                        Text("Take a screenshot of your watchlist in Apple's Stocks app, then choose it here. Tickers with a price beside them are read.")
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
            .navigationTitle("Add from a screenshot")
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
                Task { await read(new) }
            }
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
            Text("Found \(recognised.count)")
        }
        if !unknown.isEmpty {
            Section("Not found — not added") {
                ForEach(unknown) { stock in
                    Text(stock.symbol).font(.body.monospaced()).foregroundStyle(.inkSecondary)
                }
            }
        }
    }

    // MARK: Reading

    private func read(_ item: PhotosPickerItem) async {
        phase = .reading
        guard let data = try? await item.loadTransferable(type: Data.self),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            phase = .failed("Couldn't open that picture.")
            return
        }
        let pieces = await Self.recognise(image)
        let symbols = ScreenshotTickers.candidates(pieces)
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

    /// Vision text recognition, on the device. Pieces with their top-left
    /// corners as fractions of the image (Vision's origin is bottom-left).
    static func recognise(_ image: CGImage) async -> [ScreenshotTickers.Piece] {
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

    private func add() {
        let entries = found.filter { chosen.contains($0.symbol) }
            .map { Watchlist.Entry(symbol: $0.symbol, name: $0.name ?? $0.symbol) }
        session.watchlist.add(entries)
        dismiss()
    }
}
