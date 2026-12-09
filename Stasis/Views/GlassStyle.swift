import SwiftUI

/*
 统一的轻量毛玻璃表面。

 模糊只由容器提供（菜单面板一层 .ultraThinMaterial），整屏只算一次；
 卡片是半透明色 + 一层统一极淡冷色 + 渐变描边，不再叠模糊、不叠阴影。
 */

/// 所有卡片共用的极淡底色：冷蓝灰，不含黄/橙，
/// 低电量时整张卡片也不会发黄。想更明显只改这一个 opacity。
enum StasisCardTint {
    static let color = Color(red: 0.45, green: 0.58, blue: 0.72).opacity(0.11)
}

private struct StasisFrostedModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let cornerRadius: CGFloat
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: cornerRadius,
            style: .continuous
        )

        if reduceTransparency {
            content
                .background(
                    Color(nsColor: .windowBackgroundColor),
                    in: shape
                )
        } else {
            content
                .background {
                    shape
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
                }
                .background {
                    shape.fill(StasisCardTint.color)
                }
                .background {
                    if let tint {
                        shape.fill(tint)
                    }
                }
                .overlay {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.16),
                                    Color.primary.opacity(0.05),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.7
                        )
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    /// 卡片表面：半透明底 + 统一淡色 + 渐变描边，不新增背景模糊。
    func stasisFrosted(
        cornerRadius: CGFloat = 16,
        tint: Color? = nil
    ) -> some View {
        modifier(
            StasisFrostedModifier(
                cornerRadius: cornerRadius,
                tint: tint
            )
        )
    }

    /// 容器表面：整个界面唯一的一层背景模糊。
    func stasisFrostedPanel() -> some View {
        modifier(StasisFrostedPanelModifier())
    }
}

private struct StasisFrostedPanelModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor))
        } else {
            content.background(.ultraThinMaterial)
        }
    }
}
