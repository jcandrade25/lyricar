import SwiftUI

/// Aurora's backdrop: the playing cover, blurred over the whole screen, with the style's own
/// gradient underneath until the image arrives and a shade on top so lyrics stay readable.
/// A new cover cross-fades in over 1.2 s, like the web karaoke page.
struct CoverBackdrop: View {
    let url: URL?

    var body: some View {
        // Sized by an empty color and drawn as its overlay: a cover scaled to fill must never
        // propose its own size to the screen, or it pushes the lyrics out of view.
        Color.clear
            .overlay {
                ZStack {
                    Theme.style.background
                    AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 1.2))) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                                .blur(radius: 60)
                                .saturation(1.5)
                                .brightness(-0.22)
                                .scaleEffect(1.3)
                                .transition(.opacity)
                        }
                    }
                    LinearGradient(colors: [.black.opacity(0.32), .clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipped()
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
