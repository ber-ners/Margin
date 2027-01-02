//
//  EventListView.swift
//  Calendr
//
//  Created by Paker on 23/01/21.
//

import Cocoa
import RxSwift

class EventListView: NSView {

    private static var renderBagKey: UInt8 = 0

    private let disposeBag = DisposeBag()

    private let viewModel: EventListViewModel
    private let items: Observable<[EventListItem]>
    private let isVisible: Observable<Bool>

    private let contentStackView = NSStackView(.vertical)

    init(
        viewModel: EventListViewModel,
        items: Observable<[EventListItem]>? = nil,
        padding: NSEdgeInsets = .init(horizontal: 4),
        isVisible: Observable<Bool> = .just(true)
    ) {

        self.viewModel = viewModel
        self.items = items ?? viewModel.items
        self.isVisible = isVisible

        super.init(frame: .zero)

        configureLayout(padding)

        setUpBindings()
    }

    func childRect(at index: Int) -> NSRect? {
        let children = contentStackView.arrangedSubviews
        guard index >= 0, index < children.count else {
            return nil
        }
        layoutSubtreeIfNeeded()
        return children[index].frame
    }

    private func configureLayout(_ padding: NSEdgeInsets) {

        forAutoLayout()

        addSubview(contentStackView)

        contentStackView.setHuggingPriority(.required, for: .horizontal)

        contentStackView.edges(equalTo: self, margins: padding)
    }

    private func setUpBindings() {

        // Gate EventView instantiation and EventViewModel subscriptions on popover visibility
        // so closed popovers run zero 1 Hz progress timers and zero hidden Auto Layout passes.
        let activeItems = isVisible
            .distinctUntilChanged()
            .flatMapLatest { [items] visible -> Observable<[EventListItem]> in
                visible ? items : .just([])
            }
            .share(replay: 1, scope: .whileConnected)

        activeItems
            .observe(on: MainScheduler.instance)
            .withUnretained(self)
            .map { view, items in
                // Layers built for a previous render must be disposed with it.
                let renderBag = DisposeBag()
                let views: [NSView] = items.map { (item: EventListItem) -> NSView in
                    switch item {
                    case .event(let viewModel):
                        return EventView(viewModel: viewModel)

                    case .section(let text):
                        return view.makeSection(text, bag: renderBag)

                    case .interval(let viewModel):
                        return EventIntervalView(viewModel: viewModel)
                    }
                }
                objc_setAssociatedObject(view, &EventListView.renderBagKey, renderBag, .OBJC_ASSOCIATION_RETAIN)
                return views
            }
            .bind(to: contentStackView.rx.arrangedSubviews)
            .disposed(by: disposeBag)

        activeItems
            .observe(on: MainScheduler.instance)
            .map(\.isEmpty)
            .bind(to: rx.isHidden)
            .disposed(by: disposeBag)
    }

    private func makeLine(into bag: DisposeBag) -> NSView {

        let line = NSView.spacer(height: 1)
        line.wantsLayer = true

        line.rx.updateLayer
            .map { NSColor.secondaryLabelColor.effectiveCGColor }
            .bind(to: line.layer!.rx.backgroundColor)
            .disposed(by: bag)

        return line
    }

    private func makeSection(_ text: String, bag: DisposeBag) -> NSStackView {

        let line1 = makeLine(into: bag)
        let line2 = makeLine(into: bag)

        defer {
            line2.width(equalTo: line1)
        }

        let label = Label(text: text, font: .systemFont(ofSize: 11), color: .headerTextColor)

        let stack = NSStackView(views: [.dummy, line1, label, line2, .dummy]).with(alignment: .centerY)

        return NSStackView(views: [.dummy, stack]).with(orientation: .vertical)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
