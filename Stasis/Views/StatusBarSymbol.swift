import SwiftUI
import AppKit

/// 状态栏常驻图标的全部状态。macOS 14.8 没有「限充保持」的系统图标，
/// holding 用「电量档位 + 暂停徽标」近似，风格仍走 SF Symbols。
enum BatteryIconState {
    case charging(percent: Int)
    case holding(percent: Int)
    case charged
    case onBattery(percent: Int)
    case lowPowerMode(percent: Int)
    case unknown

    static func make(percent: Int,
                     isCharging: Bool,
                     isHolding: Bool,
                     isLowPowerMode: Bool,
                     hasBattery: Bool = true) -> BatteryIconState {
        guard hasBattery else { return .unknown }
        if isHolding { return .holding(percent: percent) }
        if isCharging { return .charging(percent: percent) }
        if percent >= 99 { return .charged }
        if isLowPowerMode { return .lowPowerMode(percent: percent) }
        return .onBattery(percent: percent)
    }
}

enum BatterySymbol {
    /// Image(systemName:) 遇到不存在的名字会静默变空白，
    /// 所以先用 NSImage 探测，取第一个真实存在的符号名。
    static func firstAvailable(_ names: [String]) -> String? {
        for name in names {
            if NSImage(systemSymbolName: name,
                       accessibilityDescription: nil) != nil {
                return name
            }
        }
        return nil
    }

    /// 老名字（battery.0/25/50/75/100）在 14.8.9 一定在；
    /// percent 后缀是较新系统的命名，放后面兜底。
    static func levelNames(_ percent: Int) -> [String] {
        let p: String
        switch percent {
        case 88...:    p = "100"
        case 63..<88:  p = "75"
        case 38..<63:  p = "50"
        case 13..<38:  p = "25"
        default:       p = "0"
        }
        return ["battery.\(p)", "battery.\(p)percent",
                "battery.100", "battery.100percent"]
    }

    static func mainName(for state: BatteryIconState) -> String {
        let names: [String]
        switch state {
        case .charging:
            names = ["battery.100.bolt", "battery.100percent.bolt",
                     "battery.100", "battery.100percent"]
        case .charged:
            names = ["battery.100", "battery.100percent"]
        case .holding(let p), .onBattery(let p), .lowPowerMode(let p):
            names = levelNames(p)
        case .unknown:
            names = ["battery.100", "battery.100percent"]
        }
        return firstAvailable(names) ?? "battery.100"
    }

    static func badgeName(for state: BatteryIconState) -> String? {
        switch state {
        case .holding:
            return firstAvailable(["pause.fill", "pause.circle.fill"])
        case .lowPowerMode:
            return firstAvailable(["bolt.fill", "leaf.fill"])
        case .unknown:
            return firstAvailable(["questionmark"])
        default:
            return nil
        }
    }
}

/// NSHostingView 架构下，状态栏图标用这个 SwiftUI 视图。
/// 单色 + .primary，菜单栏浅色/深色都跟相邻系统图标一个调子。
struct StatusBarSymbolView: View {
    let state: BatteryIconState

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: BatterySymbol.mainName(for: state))
                .symbolRenderingMode(.monochrome)
            if let badge = BatterySymbol.badgeName(for: state) {
                Image(systemName: badge)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 7, weight: .bold))
                    .offset(x: 3, y: 3)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(Text("Battery status"))
    }
}

/// 若以后改回 NSStatusItem.button.image，用这个更像原生：
/// isTemplate 交给系统按菜单栏外观着色。
enum StatusBarTemplateImage {
    static func image(for state: BatteryIconState) -> NSImage {
        let name = BatterySymbol.mainName(for: state)
        let image = NSImage(systemSymbolName: name,
                            accessibilityDescription: "Battery status")
            ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
