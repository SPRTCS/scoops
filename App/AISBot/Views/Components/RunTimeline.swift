import SwiftUI

/// Aktueller Gedanke des Modells (Server 1.42.1, `meta.thought`): kleines Gehirn, gedämpfte Schrift, dezenter als die
/// Arbeitsschritte. Nur der neueste Gedanke, jeder neue ersetzt ihn; nach dem Lauf verschwindet er.
struct ThoughtRow: View {
    let text: String
    var lineLimit: Int? = 3
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "brain")
                .appFont(10, weight: .medium)
                .foregroundStyle(theme.textTertiary)
                .scaledFrame(width: 14)
            Text(text)
                .appFont(12.5)
                .foregroundStyle(theme.textTertiary)
                .lineLimit(lineLimit)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Gedanke: \(text)"))
    }
}
