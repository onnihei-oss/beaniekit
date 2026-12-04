import SwiftUI
import BeanieKitCore

/// The status line (spec section 4): one row of provider LEDs on the rail colour. It never wraps;
/// items that do not fit are clipped from the end and stay readable in the tooltip and to VoiceOver.
struct BKStatusLine: View {
    struct Item: Identifiable, Hashable {
        let id: String
        let signal: WorkbenchSignal
        let name: String
        /// Only stored or live facts (truth map): "found", "key stored", "limit reached until 17:05", "checking".
        let detail: String
        /// Words for VoiceOver when the signal's own words would claim more than is known.
        var words: String? = nil
        /// True when `detail` comes from a remembered usage limit (not from a live reading).
        var limitReached = false
    }
    let items: [Item]
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: BKSpace.s16) {
            ForEach(items) { item in
                HStack(spacing: BKSpace.s6) {
                    BKLED(signal: item.signal, size: 12)
                    Text(item.name).font(BKType.monoMedium(BKSize.label)).foregroundStyle(BKColor.ink)
                    Text(item.detail).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.ink2)
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.name): \(item.detail). \(item.words ?? item.signal.words)")
                .help("\(item.name): \(item.detail)")
            }
            Spacer(minLength: BKSpace.s8)
            if let trailing { Text(trailing).font(BKType.mono(BKSize.label)).foregroundStyle(BKColor.mute).lineLimit(1).fixedSize() }
        }
        .lineLimit(1)
        .padding(.horizontal, BKSpace.s12)
        .frame(height: BKLayout.statusLine)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(BKColor.rail)
        .overlay(alignment: .top) { Rectangle().fill(BKColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status line")
        .accessibilityIdentifier("bk.statusLine")
    }
}
