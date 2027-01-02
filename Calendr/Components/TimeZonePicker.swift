//
//  TimeZonePicker.swift
//  Calendr
//
//  Created by Paker on 14/06/2026.
//

import SwiftUI

struct TimeZonePicker: View {

    @Binding var selectedIdentifier: String
    private let snapshot: TimeZoneOptionsSnapshot

    init(selectedIdentifier: Binding<String>, referenceDate: Date = .now) {
        self._selectedIdentifier = selectedIdentifier
        self.snapshot = TimeZone.cachedOptionsSnapshot(for: referenceDate)
    }

    var body: some View {
        TimeZonePickerContent(
            selectedIdentifier: selectedIdentifier,
            snapshot: snapshot,
            onSelect: { newIdentifier in
                if selectedIdentifier != newIdentifier {
                    selectedIdentifier = newIdentifier
                }
            }
        )
        .equatable()
    }
}

struct TimeZonePickerContent: View, Equatable {
    let selectedIdentifier: String
    let snapshot: TimeZoneOptionsSnapshot
    let onSelect: (String) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selectedIdentifier == rhs.selectedIdentifier
            && lhs.snapshot == rhs.snapshot
    }

    var body: some View {
        Picker("", selection: Binding(
            get: { selectedIdentifier },
            set: { onSelect($0) }
        )) {
            ForEach(snapshot.options) { option in
                Text(option.displayName)
                    .tag(option.identifier)
            }
        }
        .labelsHidden()
    }
}

#if DEBUG

#Preview {
    @Previewable @State var timeZone: String = TimeZone.current.identifier
    TimeZonePicker(selectedIdentifier: $timeZone)
        .fixedSize()
        .padding()
}

#endif
