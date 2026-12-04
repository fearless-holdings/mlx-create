import SwiftUI

/// The empty Chat's starter ideas (W4): five of the reviewed prompts, chosen by a day-seeded shuffle so the set is
/// stable within a day and changes across days. Shown only while the collection and the conversation are empty of
/// results; a click sends the text exactly as if the user had typed it.
enum ChatStarterIdeas {
    static let prompts = [
        "A lighthouse on a cliff at sunset",
        "A red fox in fresh snow",
        "A cozy reading nook with rain on the window",
        "A bowl of ramen from above, on a wooden table",
        "A vintage travel poster of Lisbon",
        "A watercolor of a hillside village in spring",
        "A portrait of an old fisherman in natural light",
        "A tiny cabin in a misty pine forest",
        "A rainy Tokyo street at night",
        "A still life of lemons and a blue jug",
        "A cutaway drawing of a treehouse",
        "A golden retriever puppy asleep on a rug",
    ]

    /// Five prompts for the day count (days since an epoch in the caller's calendar). A SplitMix64 shuffle keeps the
    /// pick deterministic without depending on Swift's randomized hashing.
    static func ideas(dayCount: Int) -> [String] {
        var state = UInt64(bitPattern: Int64(dayCount)) &* 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        var rest = prompts
        var picked: [String] = []
        for _ in 0..<5 {
            let index = Int(next() % UInt64(rest.count))
            picked.append(rest.remove(at: index))
        }
        return picked
    }

    /// Today's pick in the given calendar.
    static func ideas(for date: Date = .now, calendar: Calendar = .current) -> [String] {
        ideas(dayCount: calendar.ordinality(of: .day, in: .era, for: date) ?? 0)
    }
}

/// The line and the chips, centred where the empty gallery's text used to be.
struct ChatStarterIdeasView: View {
    let model: AppModel
    @State private var today = Date()

    var body: some View {
        VStack(spacing: MCSpacing.regular) {
            if let header = model.extensions.models.chatEmptyHeader {
                header()
            }
            Text("Describe a picture below, or start with one of these:")
                .font(.mcSupporting)
                .foregroundStyle(.secondary)
            VStack(spacing: MCSpacing.compact) {
                ForEach(ChatStarterIdeas.ideas(for: today), id: \.self) { idea in
                    Button {
                        Task { await model.chat.send(text: idea) }
                    } label: {
                        Text(idea)
                            .font(.mcSupporting)
                            .padding(.horizontal, MCSpacing.regular)
                            .frame(minHeight: MCSize.minHitTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(idea)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = Date()
        }
    }
}
