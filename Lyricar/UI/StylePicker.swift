import SwiftUI

/// Every style as a live card, two to a row. Picking one applies it at once and keeps the sheet
/// open, so styles can be compared without reopening a menu.
struct StylePicker: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(LyricTheme.allCases) { style in
                        Button { model.theme = style } label: { card(style) }
                            .buttonStyle(PressableStyle())
                            .accessibilityLabel("\(style.displayName), \(style.tagline)")
                            .accessibilityAddTraits(style == model.theme ? .isSelected : [])
                    }
                }
                .padding(16)
            }
            .background(Color.black)
            .navigationTitle("Styles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func card(_ style: LyricTheme) -> some View {
        LyricCard(theme: style, trackName: style.displayName, artist: "", previous: nil,
                  current: "Sing it before the club", next: style.tagline, compact: true)
            .frame(height: 150)
            .clipShape(.rect(cornerRadius: 22))
            .overlay {
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(style == model.theme ? Color.white : Color.white.opacity(0.1), lineWidth: style == model.theme ? 3 : 1)
            }
            .scaleEffect(style == model.theme ? 1 : 0.97)
            .animation(Theme.settle, value: model.theme)
    }
}
