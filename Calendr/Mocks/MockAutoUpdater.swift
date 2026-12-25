//
//  MockAutoUpdater.swift
//  Calendr
//
//  Created by Paker on 24/05/2026.
//

#if DEBUG

import Foundation
import RxSwift

class MockAutoUpdater: AutoUpdating {

    let status: Observable<UpdateStatus>
    let statusObserver: AnyObserver<UpdateStatus>

    let downloadProgress: Observable<UpdateDownloadProgress?>
    let downloadProgressObserver: AnyObserver<UpdateDownloadProgress?>

    let error: Observable<UpdateError>
    let errorObserver: AnyObserver<UpdateError>

    let notificationTap: Observable<NotificationAction>
    let notificationTapObserver: AnyObserver<NotificationAction>

    var didStart: (() -> Void)?
    var didStop: (() -> Void)?

    init() {
        (status, statusObserver) = BehaviorSubject.pipe(value: .initial)
        (downloadProgress, downloadProgressObserver) = BehaviorSubject.pipe(value: nil)
        (error, errorObserver) = PublishSubject.pipe()
        (notificationTap, notificationTapObserver) = PublishSubject.pipe()
    }

    func start() { didStart?() }
    func stop() { didStop?() }
    func checkRelease(userInitiated: Bool) { }
    func downloadAndInstall() { }
}

#endif
