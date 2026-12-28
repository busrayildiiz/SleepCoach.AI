import SwiftUI

struct NapPickerView: View {
    let naps: [SleepRecord]
    let onPick: (SleepRecord) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                AppSection("SLEEP RECORDS", art: .plan) {
                    ForEach(Array(naps.enumerated()), id: \.element.id) { index, nap in
                        if index > 0 { AppDivider() }
                        Button {
                            onPick(nap)
                            dismiss()
                        } label: {
                            HStack(spacing: 9) {
                                (nap.kind == .nightSleep ? AppArt.night : .nap).image(size: 32)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(nap.kind == .nightSleep ? "Night Sleep" : "\(index + 1). Nap")
                                        .homeFont(15, weight: .semibold)
                                    Text(TimeFormat.ampm(nap.date))
                                        .homeFont(13, relativeTo: .footnote)
                                        .foregroundStyle(HomeColor.muted)
                                }
                                Spacer()
                                Text(TimeFormat.minutes(nap.duration))
                                    .homeFont(14, weight: .semibold)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .foregroundStyle(HomeColor.ink)
                .padding(13)
            }
            .background(HomeColor.stage.ignoresSafeArea())
            .toolbarBackground(HomeColor.stage, for: .navigationBar)
            .navigationTitle("Select Nap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
