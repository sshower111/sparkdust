import SwiftUI

/// The way to the next page, in the bottom right corner of each one, so the thumb can stay where it is.
struct FloatingButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 22))
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .padding(.trailing, 20)
        .padding(.bottom, 8)
    }
}
