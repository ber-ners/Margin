//
//  Attachment.swift
//  Calendr
//
//  Created by Paker on 06/04/25.
//

import Foundation

enum AttachmentType {
    case event
    case reminder
}

/// A Foundation-only attachment model. EventKit decoding lives in
/// `Calendr/Import/EventKitAttachmentAdapter.swift` so this module boundary stays
/// free of EventKit imports.
struct Attachment: Equatable {
    let url: URL?
    let localURL: URL?
    let fileName: String
    let fileSize: NSNumber?
    let type: AttachmentType
}

extension Attachment {

    var directoryURL: URL {
        let container = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Group Containers")

        return switch type {
            case .event: container.appendingPathComponent("group.com.apple.calendar/Attachments")
            case .reminder: container.appendingPathComponent("group.com.apple.reminders/Container_v1/Files")
        }
    }

    func bookmarkData(using localStorage: LocalStorageProvider) -> Data? {
        switch type {
            case .event: localStorage.attachmentsBookmarkForEvents
            case .reminder: localStorage.attachmentsBookmarkForReminders
        }
    }

    func setBookmarkData(_ data: Data?, using localStorage: LocalStorageProvider) {
        switch type {
            case .event: localStorage.attachmentsBookmarkForEvents = data
            case .reminder: localStorage.attachmentsBookmarkForReminders = data
        }
    }
}
