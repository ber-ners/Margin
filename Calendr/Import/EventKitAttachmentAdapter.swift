//
//  EventKitAttachmentAdapter.swift
//  Calendr
//
//  Adapter that isolates EventKit / private KVC decoding of attachments from
//  the Foundation-only `Attachment` model in `Calendr/Models/`.
//

import EventKit

extension Attachment {

    init?(fromEvent attachment: Any) {
        guard let attachment = attachment as? NSObject else { return nil }

        do {
            self.type = .event
            self.url = try attachment.safeValue(forKey: "URL")
            self.localURL = try attachment.safeValue(forKey: "localURL")

            guard url != nil || localURL != nil else {
                return nil
            }

            if localURL == nil {
                guard let url, url.scheme?.hasPrefix("http") == true, url.host() != nil else {
                    return nil
                }
            }

            self.fileName = try attachment.safeValue(forKey: "fileName")
            self.fileSize = try attachment.safeValue(forKey: "fileSize")
        } catch {
            print("Could not decode event attachment", error.localizedDescription)
            return nil
        }
    }

    init?(fromReminder attachment: Any) {
        guard let attachment = attachment as? NSObject else { return nil }

        do {
            self.type = .reminder
            self.url = nil
            self.localURL = try attachment.safeValue(forKey: "fileURL")

            guard localURL != nil else {
                return nil
            }

            self.fileName = try attachment.safeValue(forKey: "uti")
            self.fileSize = try attachment.safeValue(forKey: "fileSize")
        } catch {
            print("Could not decode reminder attachment", error.localizedDescription)
            return nil
        }
    }
}

extension EKEvent {

    var attachments: [Attachment] {
        guard let attachments: [Any] = try? safeValue(forKey: "attachments") else {
            return []
        }

        return attachments.compactMap(Attachment.init(fromEvent:))
    }
}
