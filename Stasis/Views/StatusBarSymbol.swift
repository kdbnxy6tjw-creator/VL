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

/// NSImage 是 MainActor 隔离的；整组名字只在主线程解析一次，
/// 菜单栏每次刷新重绘 body 时不再重复创建 NSImage。
@MainActor
enum BatterySymbol {
    static func firstAvailable(_ names: [String]) -> String? {
        for name in names {
            if NSImage(systemSymbolName: name,
                       accessibilityDescription: nil) != nil {
                return name
            }
        }
        return nil
    }

    static let fallback = "battery.100"

    static let chargingName: String = firstAvailable([
        "battery.100.bolt", "battery.100percent.bolt"
    ]) ?? fallback

    static let chargedName: String = firstAvailable([
        "battery.100", "battery.100percent"
    ]) ?? fallback

    /// 五个档位各解析一次；老名字在 14.8.9 一定在，percent 后缀是新系统。
    static let levelNames: [String] = ["0", "25", "50", "75", "100"].map { bucket in
        firstAvailable(["battery.\(bucket)", "battery.\(bucket)percent"]) ?? fallback
    }

    static let holdingBadge: String? = firstAvailable(["pause.fill", "pause.circle.fill"])
    static let lowPowerBadge: String? = firstAvailable(["bolt.fill", "leaf.fill"])
    static let unknownBadge: String? = firstAvailable(["questionmark"])
    static let boltBadge: String? = firstAvailable(["bolt.fill"])

    static func name(forLevel percent: Int) -> String {
        switch percent {
        case 88...:   return levelNames[4]
        case 63..<88: return levelNames[3]
        case 38..<63: return levelNames[2]
        case 13..<38: return levelNames[1]
        default:      return levelNames[0]
        }
    }

    static func mainName(for state: BatteryIconState) -> String {
        switch state {
        case .charging:
            return chargingName == fallback ? name(forLevel: 100) : chargingName
        case .charged, .unknown:
            return chargedName
        case .holding(let p), .onBattery(let p), .lowPowerMode(let p):
            return name(forLevel: p)
        }
    }

    static func badgeName(for state: BatteryIconState) -> String? {
        switch state {
        case .charging:
            // 系统没有专门的充电电池符号时，用闪电徽标补上状态。
            return chargingName == fallback ? boltBadge : nil
        case .holding:   return holdingBadge
        case .lowPowerMode: return lowPowerBadge
        case .unknown:   return unknownBadge
        default:         return nil
        }
    }
}

/// NSHostingView 架构下，状态栏图标用这个 SwiftUI 视图。
/// 用 AppKit 的动态 labelColor，菜单栏深浅外观切换时自动跟着变。
struct StatusBarSymbolView: View {
    let state: BatteryIconState
    var showBadge: Bool = true

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: BatterySymbol.mainName(for: state))
                .symbolRenderingMode(.monochrome)
            if showBadge {
                if let badge = BatterySymbol.badgeName(for: state) {
                    Image(systemName: badge)
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 7, weight: .bold))
                        .offset(x: 3, y: 3)
                }
            }
        }
        .foregroundStyle(Color(nsColor: .labelColor))
        .accessibilityLabel(Text("Battery status"))
    }
}

/// 若以后改回 NSStatusItem.button.image，用这个更像原生：
/// isTemplate 交给系统按菜单栏外观着色。
@MainActor
enum StatusBarTemplateImage {
    static func image(for state: BatteryIconState) -> NSImage {
        let image = NSImage(systemSymbolName: BatterySymbol.mainName(for: state),
                            accessibilityDescription: "Battery status")
            ?? NSImage()
        image.isTemplate = true
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}
