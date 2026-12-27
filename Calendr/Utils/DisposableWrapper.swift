//
//  DisposableWrapper.swift
//  Calendr
//
//  Created by Paker on 21/09/2024.
//

import Cocoa
import RxSwift

struct DisposableWrapper<T> {

    private let value: T
    private let disposable: Disposable

    init(value: T, disposable: Disposable) {
        self.value = value
        self.disposable = disposable
    }

    func disposed(by bag: DisposeBag) -> T {
        bag.insert(disposable)
        return value
    }
}
