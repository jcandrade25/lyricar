import LyricsKit
import SwiftUI

/// A line as the card shows it.
struct SungLine: Identifiable {
    /// Its place in the song, from 1. A line stays the same view from one update to the next.
    let id: Int
    let text: String
    let next: String?
    fileprivate let from: Date
    fileprivate let until: Date
}

/// The line being sung and the ones after it, one over the other, each there only while it is sung.
/// iOS moves them on by itself, so the card follows the song without an update per line, which iOS
/// rations (`CardLines`).
struct SungLines<Row: View>: View {
    let state: LyricActivityAttributes.ContentState
    /// iOS draws every update twice, the second time as the card looks once it is stale. By then the
    /// last line is the one on screen.
    let isStale: Bool
    var alignment = Alignment.topLeading
    @ViewBuilder let row: (SungLine) -> Row
    /// The always-on display does not run timers by the second. There the app updates every line.
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        let lines = isStale ? state.sungLines.suffix(1) : isLuminanceReduced ? state.sungLines.prefix(1) : state.sungLines[...]
        if lines.count == 1, let line = lines.first {
            row(line)
        } else {
            ZStack(alignment: alignment) {
                ForEach(lines) { line in
                    row(line)
                        .mask { Block(at: line.from, untilThen: false) }
                        .mask { Block(at: line.until, untilThen: true) }
                        .accessibilityHidden(line.id != lines.first?.id)
                }
            }
        }
    }
}

private extension LyricActivityAttributes.ContentState {
    var sungLines: [SungLine] {
        let ahead = linesAhead ?? []
        let first = SungLine(id: lineNumber, text: currentLine, next: nextLine, from: trackStart, until: ahead.first?.startsAt ?? trackEnd)
        return [first] + ahead.enumerated().map { place, line in
            let next = place + 1 < ahead.count ? ahead[place + 1] : nil
            return SungLine(id: lineNumber + place + 1, text: line.text, next: next?.text,
                            from: line.startsAt, until: next?.startsAt ?? trackEnd.addingTimeInterval(3600))
        }
    }
}

/// Covers everything from a moment on, or until it. Of what a Live Activity can draw only timers
/// change by themselves, so this is one: a second long, in a font where the 1 is a solid block and
/// nothing else can be seen (scripts/make_step_font.py).
private struct Block: View {
    let at: Date
    let untilThen: Bool

    var body: some View {
        Text(timerInterval: at.addingTimeInterval(-1)...at, countsDown: untilThen, showsHours: false)
            .font(.custom("LyricarStep", fixedSize: 10))
            .environment(\.locale, Locale(identifier: "en_US_POSIX"))
            // On a card a timer takes all the width it is offered, and inside the app (the style
            // sheets) only what it needs. Either way the block ends up at the end of these 40 points.
            // With `fixedSize` in their place a card shows no line at all.
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .frame(width: 40, height: 10, alignment: .trailing)
            .frame(width: 10, height: 10, alignment: .trailing)
            .scaleEffect(60)
    }
}
