//
//  NSViewController+Rx.swift
//  Calendr
//
//  Created by Paker on 13/03/2021.
//

import AppKit
import RxSwift

extension Reactive where Base: NSViewController {

    var viewDidAppear: Observable<Void> {
        methodInvoked(#selector(Base.viewDidAppear)).void()
    }
}
