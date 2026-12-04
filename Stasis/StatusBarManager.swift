import AppKit
import Defaults
import SwiftUI

@MainActor
class StatusBarManager: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let viewModel: MenuViewModel
    private let popover = NSPopover()
    private var displayLocationObserver: Defaults.Observation?
    private var contentController: NSHostingController<AnyView>?
    private var hasPresentedOnce = false

    init(viewModel: MenuViewModel) {
        self.viewModel = viewModel
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )
        super.init()
        statusItem.length = Defaults[.batteryPercentageDisplayLocation] == .nextToIcon ? 79 : 46
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        setupPersistentHostingView()
        displayLocationObserver = Defaults.observe(.batteryPercentageDisplayLocation) { [weak self] change in
            Task { @MainActor [weak self] in
                self?.statusItem.length = change.newValue == .nextToIcon ? 79 : 46
            }
        }
    }

    func setPopoverContent<V: View>(_ view: V) {
        let controller: NSHostingController<AnyView>

        if let existing = contentController {
            existing.rootView = AnyView(view)
            controller = existing
        } else {
            controller = NSHostingController(rootView: AnyView(view))
            contentController = controller
        }

        controller.view.frame = NSRect(x: 0, y: 0, width: 390, height: 1)
        controller.view.layoutSubtreeIfNeeded()
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 390, height: controller.view.fittingSize.height)
    }

    /// 第一次真正显示前先在原地排一次版，
    /// 避免弹窗淡入动画和 SwiftUI 首次布局挤在同一帧里。
    private func prepareForFirstPresentation() {
        guard !hasPresentedOnce,
              let controller = contentController else { return }

        controller.view.layoutSubtreeIfNeeded()

        let fittingSize = controller.view.fittingSize
        if fittingSize.height > 1 {
            popover.contentSize = NSSize(width: 390, height: fittingSize.height)
        }
    }

    private func setupPersistentHostingView() {
        guard let button = statusItem.button else { return }

        let rootView = StatusBarContentView(viewModel: viewModel)
        let hosting = PassthroughHostingView(rootView: rootView)

        button.subviews.forEach { $0.removeFromSuperview() }
        button.title = ""
        button.image = nil
        button.isBordered = false
        (button.cell as? NSButtonCell)?.highlightsBy = []
        (button.cell as? NSButtonCell)?.showsStateBy = []
        button.target = self
        button.action = #selector(togglePopover(_:))

        hosting.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
            hosting.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -4),
            hosting.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 7),
            hosting.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -7),
        ])
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }

        showPopover()
    }

    func showPopover() {
        guard !popover.isShown else { return }
        guard let button = statusItem.button else { return }
        prepareForFirstPresentation()
        viewModel.menuWillOpen()
        // 首帧不做淡入动画：省掉一次和首帧布局抢时间的窗口动画。
        popover.animates = hasPresentedOnce
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        hasPresentedOnce = true
        button.highlight(false)
    }

    func popoverDidClose(_ notification: Notification) {
        viewModel.menuDidClose()
    }
}

private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    // Workaround: Swift 6.2/6.3 EarlyPerfInliner crashes on the synthesized
    // deinit of NSHostingView subclasses (swiftlang/swift#87736, #90385).
    @_optimize(none)
    deinit {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct StatusBarContentView: View {
    let viewModel: MenuViewModel
    @Default(.batteryPercentageDisplayLocation) var percentageDisplayLocation
    @Default(.showBatteryStateInStatusIcon) var showState

    var body: some View {
        BatteryIndicatorView(
            batteryLevel: viewModel.displayPercentage,
            chargingMode: viewModel.chargingMode,
            powerSource: viewModel.powerSource,
            adapterConnected: viewModel.adapterConnected,
            isLowPowerModeEnabled: viewModel.isLowPowerModeEnabled,
            percentageDisplayLocation: percentageDisplayLocation,
            showState: showState
        )
        .fixedSize()
        .offset(y: -1)
    }
}
