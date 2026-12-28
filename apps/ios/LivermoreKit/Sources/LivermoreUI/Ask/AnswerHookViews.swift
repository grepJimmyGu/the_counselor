import LivermoreKit
import SwiftUI

// Slice M3: an answer first shows its hook (headline, at most one figure, one
// date line), then "Show the details" and up to three follow-ups. The full
// card opens in place, unchanged.

/// The hook of an answer, with its actions under it.
struct HookCard<FollowUps: View>: View {
    let hook: AnswerHook
    let detailsOpen: Bool
    let toggleDetails: () -> Void
    @ViewBuilder let followUps: FollowUps

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The largest type on the screen: the answer itself.
            WordFlowText(hook.headline).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("ask-hook-headline")
            if let figure = hook.figure {
                Text(figure).font(.title2.weight(.bold).monospacedDigit())
            }
            if let date = hook.dateLine {
                Text(date).font(.footnote).foregroundStyle(.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button(action: toggleDetails) {
                Label(detailsOpen ? "Hide the details" : "Show the details",
                      systemImage: detailsOpen ? "chevron.up" : "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.brand)
            .accessibilityIdentifier("ask-hook-details")
            followUps
        }
        .padding(Metrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                .strokeBorder(Color.hairline.opacity(0.6), lineWidth: 0.5)
        )
    }
}

/// A follow-up row: a question to tap, marked when it uses a daily question.
struct FollowUpLabel: View {
    let followUp: FollowUp

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(Color.brand).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(followUp.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.brand)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if followUp.usesQuestion {
                    Text("Uses one of your questions").font(.caption2).foregroundStyle(.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }
}

/// An earlier answer folded to one line; tapping opens it again.
struct OneLineAnswer: View {
    let text: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(text).font(.subheadline).foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.inkSecondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: Metrics.controlRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens this answer again.")
        .accessibilityIdentifier("ask-one-line")
    }
}

/// While a computed answer is read: the hook's shape.
struct HookSkeleton: View {
    var body: some View {
        Card {
            SkeletonBlock(height: 24)
            SkeletonBlock(height: 24, width: 220)
            SkeletonBlock(height: 14, width: 160)
        }
    }
}
