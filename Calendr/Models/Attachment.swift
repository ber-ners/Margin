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

/// A Foundation-only attachment model, kept free of EventKit imports.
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
}
