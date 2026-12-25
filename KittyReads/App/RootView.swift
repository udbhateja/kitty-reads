import SwiftUI

/// The first screen. It only shows the app's name until Home is built.
struct RootView: View {
    var body: some View {
        Text("Kitty Reads")
            .font(.custom("AnekLatin-Medium", size: 34, relativeTo: .largeTitle).weight(.heavy))
    }
}

#Preview {
    RootView()
}
