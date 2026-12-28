import SwiftUI

/// A sentence laid out word by word, so a figure never splits across lines.
///
/// SwiftUI's `Text` breaks after a currency sign: "+$" at the end of one line
/// and "2.9B" at the start of the next, at ordinary text sizes as well as the
/// largest. A word joiner (U+2060) does not stop it, and Core Text alone does
/// not break there, so the break is SwiftUI's own. Laying the sentence out
/// one word at a time keeps "+$2.9B" and "$151,943" whole.
///
/// Font and colour come from the environment, as for `Text`:
///
///     WordFlowText(fact.sentence).font(.title3.weight(.semibold))
///
/// VoiceOver reads the sentence once, as one element.
struct WordFlowText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    private var words: [String] {
        text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    }

    var body: some View {
        // Each word carries its own trailing no-break space, so the gap
        // between words is exactly a space at the current font and size:
        // no spacing constant to keep in step with Dynamic Type.
        FlowLayout(spacing: 0, lineSpacing: 2) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(index == words.count - 1 ? word : word + "\u{00A0}")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}
