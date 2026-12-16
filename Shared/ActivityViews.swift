import SwiftUI
import WidgetKit

/// Live Activity body, shared so the app's gallery can render it. `familyOverride`
/// stands in for the read-only `activityFamily` environment value.
struct LyricActivityView: View {
    let state: LyricActivityAttributes.ContentState
    let isStale: Bool
    var familyOverride: ActivityFamily?
    @Environment(\.activityFamily) private var environmentFamily
    private var family: ActivityFamily { familyOverride ?? environmentFamily }

    var body: some View {
        let theme = state.theme
        switch family {
        case .small:
            SmallActivityView(state: state, isStale: isStale, theme: theme)
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    StyleMark(theme: theme, isLive: state.isPlaying)
                    Text("\(state.trackName) \u{00B7} \(state.artist)")
                        .lineLimit(1)
                }
                .font(theme.label(13))
                .foregroundStyle(theme.dim)

                SungLines(state: state, isStale: isStale) { line in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(line.text)
                            .font(theme.lyric(24))
                            .foregroundStyle(isStale ? theme.dim : theme.ink)
                            .shadow(color: theme.glow, radius: 5)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.opacity)
                        if let next = line.next {
                            Text(next)
                                .font(theme.lyric(16))
                                .foregroundStyle(theme.dim)
                                .lineLimit(1)
                        }
                    }
                }
                HStack(spacing: 14) {
                    ThemedProgress(theme: theme, start: state.trackStart, end: state.trackEnd,
                                   isPlaying: state.isPlaying, fraction: state.pausedFraction)
                    IntentTransport(theme: theme, isPlaying: state.isPlaying)
                }
            }
        .overlay(alignment: .topTrailing) {
            Text(timerInterval: state.trackStart...state.trackEnd, countsDown: false)
                .font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.yellow)
                .multilineTextAlignment(.trailing).frame(width: 44, alignment: .trailing)
        }
            .padding(16)
        }
    }
}

/// The card on the CarPlay dashboard and in the Watch Smart Stack. The line being sung comes
/// first, whole and at its full size. What does not fit under it stays out: first the song's
/// name, which CarPlay already shows next to the card, then the next line. Only a line that
/// needs more than three rows gets smaller.
private struct SmallActivityView: View {
    let state: LyricActivityAttributes.ContentState
    let isStale: Bool
    let theme: LyricTheme

    var body: some View {
        SungLines(state: state, isStale: isStale, alignment: .leading) { line in
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    sung(line)
                    next(line)
                    song
                }
                VStack(alignment: .leading, spacing: 4) {
                    sung(line)
                    next(line)
                }
                sung(line)
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            Text(timerInterval: state.trackStart...state.trackEnd, countsDown: false)
                .font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.yellow)
                .multilineTextAlignment(.trailing).frame(width: 44, alignment: .trailing)
        }
        .padding(10)
    }

    private func sung(_ line: SungLine) -> some View {
        Text(line.text)
            .font(theme.lyric(16))
            .foregroundStyle(theme.ink)
            .shadow(color: theme.glow, radius: 4)
    }

    @ViewBuilder private func next(_ line: SungLine) -> some View {
        if let next = line.next {
            Text(next)
                .font(theme.lyric(12))
                .foregroundStyle(theme.dim)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private var song: some View {
        HStack(spacing: 4) {
            if StripeMark.has(theme) {
                StripeMark(theme: theme, height: 9)
            }
            Text(theme.uppercaseLabels ? state.trackName.uppercased() : state.trackName)
                .font(theme.label(11))
                .foregroundStyle(theme.accent)
                .lineLimit(1)
        }
    }
}
