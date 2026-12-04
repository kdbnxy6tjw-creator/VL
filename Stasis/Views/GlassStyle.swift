import SwiftUI

/*
 统一的轻量毛玻璃表面。

 之前是两套渲染路径：
 macOS 26 走 Liquid Glass（glassEffect + GlassEffectContainer），
 旧系统走 .thinMaterial，观感不一致，而且面板里每张卡片
 各开一层实时背景模糊 + 外阴影，打开菜单第一帧最贵。

 现在只有一套：
 - 模糊只由容器提供（菜单面板一层 .ultraThinMaterial），整屏只算一次；
 - 卡片只是半透明色 + 一层渐变描边，不再叠模糊、不叠阴影。

 这样既保留毛玻璃观感，也不会因为卡片数量增加而线性变慢。
 */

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
    /// 卡片表面：半透明底 + 渐变描边，不新增背景模糊。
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
