import LyricsKit
import SwiftUI

/// The line being sung, filled in as the voice moves through it: the part already sung in the
/// style's `sung` color, the rest dimmed. This is the web karaoke page's word fill, drawn per
/// character because LRC only times whole lines. It redraws 30 times a second, and only while
/// the song plays; a paused song shows the line exactly where it stopped.
struct SweepLine: View {
    let engine: LyricsEngine
    let line: LyricLine
    var size: CGFloat = 30
    var alignment: TextAlignment = .leading
    var minimumScale: CGFloat = 1

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !engine.isPlaying)) { context in
            Text(filled(progress(at: context.date)))
                .font(Theme.lyric(size))
                .multilineTextAlignment(alignment)
                .minimumScaleFactor(minimumScale)
        }
    }

    /// 0...1 through the line. A sung line rarely fills the whole gap to the next one, so the sweep
    /// finishes after about 85 ms per character, or at the next line, whichever comes first.
    private func progress(at date: Date) -> Double {
        guard !line.isInstrumental, let position = engine.positionMs(at: date) else { return 0 }
        let lines = engine.document?.lines ?? []
        let end = lines.indices.contains(line.id + 1) ? lines[line.id + 1].startMs : (engine.track?.durationMs ?? line.startMs + 4000)
        let gap = Double(max(end - line.startMs, 1))
        let singing = min(gap, max(1200, Double(line.text.count) * 85))
        return min(max(Double(position - line.startMs) / singing, 0), 1)
    }

    private func filled(_ progress: Double) -> AttributedString {
        let style = Theme.style
        var out = AttributedString(line.displayText)
        out.foregroundColor = style.unsung
        let count = out.characters.count
        guard count > 0, progress > 0 else { return out }
        let exact = progress * Double(count)
        let whole = min(Int(exact), count)
        if whole > 0 {
            out[out.startIndex..<out.index(out.startIndex, offsetByCharacters: whole)].foregroundColor = style.sung
        }
        if whole < count {
            // The character being sung right now fades in, so the fill glides instead of ticking.
            let start = out.index(out.startIndex, offsetByCharacters: whole)
            out[start..<out.index(afterCharacter: start)].foregroundColor = style.unsung.mix(with: style.sung, by: exact - Double(whole))
        }
        return out
    }
}
