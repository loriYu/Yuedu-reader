import SwiftUI

// MARK: - Design System: 界面效果 (Interface Effects)

/// The surface every floating element in the app sits on — the mini player, the
/// reader's toolbars, control bars and quick panels. One entry point so the two
/// knobs in 外觀主題 › 界面效果 reach all of them:
///
/// - **毛玻璃** + **透明度** — whether the surface blurs what is behind it, and how
///   much of that blur shows through. Transparency 100% leaves the material
///   untouched (the app's original look); below that an opaque fill fades in over
///   the blur, so the slider is continuous and legibility only improves as it
///   drops. With the toggle off the surface is that fill alone.
/// - **光暈** — a tinted glow bleeding out of the surface's edge, off by default. It
///   layers on top of whatever drop shadow the caller already has rather than
///   replacing it, so a floating element keeps its depth with the glow off.
extension View {
    /// Applies the user's 界面效果 to a floating element.
    ///
    /// - Parameters:
    ///   - shape: The element's outline. Both the surface and the glow take it.
    ///   - fill: The solid color behind the blur — what the element looks like with
    ///     毛玻璃 off. Reader chrome passes `readerTheme.barColor`; app chrome
    ///     defaults to `DSColor.surface`.
    ///   - glowTint: Glow color. Defaults to the colour picked in 界面效果, else the
    ///     active app theme's accent, so the glow follows 外觀主題 without every
    ///     caller restating it.
    func floatingSurface<SurfaceShape: InsettableShape>(
        in shape: SurfaceShape,
        fill: Color = DSColor.surface,
        glowTint: Color? = nil
    ) -> some View {
        modifier(FloatingSurfaceModifier(shape: shape, fill: fill, glowTint: glowTint))
    }

    /// The floating surface without the 光暈.
    ///
    /// The reading assistant's composer and the controls floating with it need this:
    /// glass samples the glow drawn behind it, so the whole input surface turns
    /// accent-tinted, reads as a focused field, and its placeholder loses contrast.
    func floatingSurfaceBackground<SurfaceShape: InsettableShape>(
        in shape: SurfaceShape,
        fill: Color = DSColor.surface
    ) -> some View {
        modifier(InterfaceSurfaceModifier(shape: shape, fill: fill, glassAllowed: true))
    }

    /// The 光暈 alone, for elements that already own their background and only need
    /// the glow (e.g. chrome painted with an opaque theme color).
    func interfaceGlow<SurfaceShape: Shape>(
        in shape: SurfaceShape,
        tint: Color? = nil
    ) -> some View {
        modifier(InterfaceGlowModifier(shape: shape, tint: tint))
    }

    /// The surface a `Form`/`List` section card sits on. Apply to a `Section` (or a
    /// single row) in place of a hardcoded `DSColor.surface` row background.
    ///
    /// - Parameter fill: The opaque card color — what the section looks like with
    ///   分組卡片 off, and the fill 透明度 fades in over the glass.
    func interfaceSectionSurface(fill: Color = DSColor.surface) -> some View {
        modifier(InterfaceSectionSurfaceModifier(fill: fill))
    }

    /// The surface a hand-drawn card sits on — settings rows built as buttons or
    /// stacks rather than list rows, stat cards, detail-page cards. Same material
    /// and same 分組卡片 switch as `interfaceSectionSurface()`; this one attaches as
    /// a background because there is no list row to hand it to.
    ///
    /// - Parameters:
    ///   - shape: The card's outline, matching whatever the caller already passed to
    ///     `.background(_:in:)`.
    ///   - fill: The opaque card color.
    ///   - paintsCardArtwork: Pass `true` only for bookshelf rows, which may wear the
    ///     imported background picture; other surfaces stay plain.
    func interfaceCardSurface<SurfaceShape: InsettableShape>(
        in shape: SurfaceShape,
        fill: Color = DSColor.surface,
        paintsCardArtwork: Bool = false
    ) -> some View {
        modifier(InterfaceCardSurfaceModifier(shape: shape, fill: fill, paintsCardArtwork: paintsCardArtwork))
    }

    /// `interfaceCardSurface(in:)` for cards that had a bare `.background(_)` — the
    /// rounding is done by a `clipShape` further out, so the surface itself is square.
    func interfaceCardSurface(
        fill: Color = DSColor.surface,
        paintsCardArtwork: Bool = false
    ) -> some View {
        modifier(InterfaceCardSurfaceModifier(shape: Rectangle(), fill: fill, paintsCardArtwork: paintsCardArtwork))
    }
}

/// 毛玻璃 + 透明度 painted as a background, without the glow. The one place the app
/// builds that surface: `floatingSurface`, `interfaceSectionSurface` and
/// `interfaceCardSurface` all route through here and differ only in what gates the
/// glass and how the result gets attached.
private struct InterfaceSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let fill: Color
    /// The caller's own gate. Floating chrome passes `true` — it is the functional
    /// layer, where the system design puts glass unconditionally. Content-layer
    /// cards pass 分組卡片, which is opt-in.
    let glassAllowed: Bool
    /// Whether this surface may wear the user-authored bookshelf card artwork. Only
    /// the bookshelf book/folder rows pass `true`; every other surface stays plain
    /// fill/glass and never picks up the imported background picture.
    var paintsCardArtwork: Bool = false
    /// How far the glass overhangs the shape top and bottom. Only list rows pass one:
    /// see `InterfaceSectionSurfaceModifier`.
    var glassVerticalBleed: CGFloat = 0

    @Bindable private var settings = GlobalSettings.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    /// Reduce Transparency is a system-level request for solid surfaces; it outranks
    /// a cosmetic preference, so it forces the opaque fill regardless of the toggle.
    private var usesFrostedGlass: Bool {
        glassAllowed && settings.interfaceFrostedGlass && !reduceTransparency
    }

    /// The active theme's card artwork for this appearance, or nil for the plain fill.
    /// Card background follows the selected theme; there is no separate per-user
    /// overlay layer.
    private var cardLayer: AppearanceCardBackgroundLayer? {
        guard paintsCardArtwork else { return nil }
        guard let background = settings.appearanceCardBackground, !background.isEmpty else {
            if settings.appearanceCardBackground != nil {
                AppLogger.info("⟐ 卡片表面取值: 主题背景存在但整体为空")
            }
            return nil
        }
        let layer = background.layer(for: colorScheme == .dark ? .dark : .light)
        AppLogger.info("⟐ 卡片表面取值", context: [
            "fileName": layer.imageFileName ?? "nil",
            "layerEmpty": layer.isEmpty
        ])
        return layer.isEmpty ? nil : layer
    }

    /// Opacity of whatever is painted over the glass: 透明度 100% leaves the glass
    /// untouched, and the paint fades in as it drops.
    private var paintOpacity: Double {
        1 - settings.interfaceGlassTransparency
    }

    /// Fill opacity for this surface. Bookshelf cards ride their own slider
    /// (`bookshelfCardFillOpacity`), independent of the global 透明度; every other
    /// surface keeps fading with the global transparency.
    private var effectiveFillOpacity: Double {
        paintsCardArtwork ? settings.bookshelfCardFillOpacity : paintOpacity
    }

    func body(content: Content) -> some View {
        if paintsCardArtwork {
            // 书架书籍卡片 / 分组行：不叠毛玻璃材料（壁纸清晰透出，不模糊）。
            // 纯色底按「卡片底色透明度」滑杆走：滑杆值即底色透明度，1 = 全透。
            // 可选背景图 artwork 叠在纯色底之上；边框由 layer 控制。
            let fillAlpha = 1 - settings.bookshelfCardFillOpacity
            if let cardLayer {
                content
                    .background(fill.opacity(fillAlpha), in: shape)
                    .background(
                        AppearanceCardArtwork(layer: cardLayer, shape: shape, paintOpacity: 1).clipShape(shape)
                    )
            } else {
                content
                    .background(fill.opacity(fillAlpha), in: shape)
            }
        } else if usesFrostedGlass {
            // Card artwork is the card's *paint*, not what the card is made of. It used
            // to replace the whole surface, so a pack carrying a plain white card
            // background (山风 - 春水漾) left 分組卡片 and every floating control opaque
            // white no matter how 毛玻璃 and 透明度 were set. The artwork now takes the
            // plain fill's place over the glass; the plain fill still fades with 透明度,
            // while the imported background image stays at its own imageOpacity.
            if let cardLayer {
                content
                    .background(fill.opacity(effectiveFillOpacity), in: shape)
                    .background(
                        AppearanceCardArtwork(layer: cardLayer, shape: shape, paintOpacity: paintOpacity)
                            .clipShape(shape)
                    )
                    .modifier(FrostedGlassBackground(shape: shape, verticalBleed: glassVerticalBleed))
            } else {
                content
                    // Fades in over the blur as 透明度 drops; invisible at 100%.
                    .background(fill.opacity(effectiveFillOpacity), in: shape)
                    .modifier(FrostedGlassBackground(shape: shape, verticalBleed: glassVerticalBleed))
            }
        } else if let cardLayer {
            // Without glass the artwork replaces the plain fill entirely — a card
            // painting is the whole surface, and layering it over the themed colour
            // would tint it.
            content
                .background(AppearanceCardArtwork(layer: cardLayer, shape: shape).clipShape(shape))
        } else {
            content.background(fill, in: shape)
        }
    }
}

/// Draws one card-background layer: an optional flat fill, the artwork over it
/// (stretched, or nine-sliced so a drawn border keeps its corners), and an optional
/// hairline border on top.
private struct AppearanceCardArtwork<SurfaceShape: InsettableShape>: View {
    let layer: AppearanceCardBackgroundLayer
    /// The card's outline; the border strokes this same shape so it rounds with the
    /// card instead of staying a square rectangle behind the clipped background.
    let shape: SurfaceShape
    /// Scales the fill and the picture, never the border: over glass the paint fades
    /// with 透明度, while the edge stays as crisp as the pack drew it.
    var paintOpacity: Double = 1

    var body: some View {
        let drawnImage = artworkImage
        ZStack {
            if let fillHex = layer.fillHex {
                Color(uiColor: AppearanceThemePreset.hex(fillHex))
                    // 纯色底色随玻璃透明度淡出；背景图不跟随（见下方 image）。
                    .opacity(layer.fillOpacity * paintOpacity)
            }
            if let image = artworkImage {
                imageView(image)
                    // 用户主动导入的背景图始终按自身不透明度显示，不被玻璃透明度压透明。
                    .opacity(layer.imageOpacity)
            }
            let borderVisible = (layer.borderEnabled ?? (layer.borderWidth > 0)) && layer.borderWidth > 0
            if let borderHex = layer.borderHex, borderVisible {
                shape
                    .strokeBorder(
                        Color(uiColor: AppearanceThemePreset.hex(borderHex))
                            .opacity(layer.borderOpacity),
                        lineWidth: layer.borderWidth
                    )
            }
        }
        .onAppear {
            if let fileName = layer.imageFileName {
                AppearanceCardBackgroundImageStore.shared.prefetch(fileName: fileName)
            }
            let imageSize = drawnImage.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "nil"
            let imageScale = drawnImage?.scale ?? 0
            let alphaInfo = drawnImage.map { String($0.cgImage?.alphaInfo.rawValue ?? 0) } ?? "nil"
            AppLogger.info("⟐ 卡片背景繪製", context: [
                "fileName": layer.imageFileName ?? "nil",
                "hasImage": drawnImage != nil,
                "imageSize": imageSize,
                "imageScale": imageScale,
                "alphaInfo": alphaInfo,
                "imageOpacity": layer.imageOpacity,
                "fillHex": layer.fillHex.map { String(format: "#%06X", $0) } ?? "nil",
                "fillOpacity": layer.fillOpacity,
                "mode": layer.mode.rawValue,
                "slice": "\(String(format: "%.2f", layer.sliceTop))/\(String(format: "%.2f", layer.sliceRight))/\(String(format: "%.2f", layer.sliceBottom))/\(String(format: "%.2f", layer.sliceLeft))",
                "bandScale": layer.bandScale,
                "direction": layer.sliceDirection.rawValue,
                "pad": "\(layer.padTop.map { String(format: "%.0f", $0) } ?? "-")/\(layer.padBottom.map { String(format: "%.0f", $0) } ?? "-")/\(layer.padLeft.map { String(format: "%.0f", $0) } ?? "-")/\(layer.padRight.map { String(format: "%.0f", $0) } ?? "-")",
                "borderHex": layer.borderHex.map { String(format: "#%06X", $0) } ?? "nil",
                "borderWidth": layer.borderWidth,
                "paintOpacity": paintOpacity
            ])
        }
    }

    private var artworkImage: UIImage? {
        guard let name = layer.imageFileName, !name.isEmpty else { return nil }
        return AppearanceCardBackgroundImageStore.shared.image(fileName: name)
    }

    @ViewBuilder
    private func imageView(_ image: UIImage) -> some View {
        switch layer.mode {
        case .stretch:
            // 整幅拉满卡片，宽高比允许变形。
            Image(uiImage: image).resizable()
        case .cover:
            // 保持源图宽高比、居中铺满卡片、超出部分裁掉、不变形。
            // 显式按卡片尺寸约束并裁剪：背景视图在 ZStack/`.background` 内尺寸回退
            // 不确定时，裸 fill 会让图片退回原始尺寸，出现重复条带与溢出。
            GeometryReader { proxy in
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            }
        case .nineSlice:
            // 标准九宫自绘：四角/四边帽块固定不压扁，中心条带按方向拉伸；
            // 帽块显示带宽跟随切片分数 × 边饰倍数（bandScale）。
            NineSlicedImage(image: image, layer: layer)
        }
    }
}

/// 标准九宫（nine-patch）卡片背景：四角保留源图比例，四边帽块沿各自轴向拉伸，
/// 中心块铺满卡片；帽块带宽 = 切片分数 × 边饰倍数。替代 SwiftUI 自带 capInsets
/// 无法接入边饰倍数与拉伸方向的简化路径。
private struct NineSlicedImage: View {
    let image: UIImage
    let layer: AppearanceCardBackgroundLayer

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
            guard let cg = image.cgImage, size.width > 0, size.height > 0 else { return }
            let sw = CGFloat(cg.width)
            let sh = CGFloat(cg.height)
            let scale = image.scale > 0 ? image.scale : 1
            // UIKit 点尺寸；帽块目标按源图点尺寸固定，不随卡片宽/高比分摊，
            // 否则四角与边带在卡片宽高比 ≠ 素材宽高比时会被压扁或拉高。
            let iw = image.size.width > 0 ? image.size.width : sw / scale
            let ih = image.size.height > 0 ? image.size.height : sh / scale
            guard sw > 0, sh > 0, iw > 0, ih > 0 else { return }

            let band = max(layer.bandScale, 0.2)
            // 源帽块点尺寸（占源图比例）。
            let sL_i = iw * layer.sliceLeft
            let sR_i = iw * layer.sliceRight
            let sT_i = ih * layer.sliceTop
            let sB_i = ih * layer.sliceBottom
            // 帽块统一等比系数：横、纵共用同一个 s，保证四角与边带保持源图宽高比，
            // 不被宽、高两个方向分别压缩而把山水拉扁。
            let sx = size.width / iw
            let sy = size.height / ih
            var s = min(sx, sy, 1)
            // 再钳制到"帽块合计不超过卡片"：缩小方向最多到两根切线重叠（帽块趋近 0），
            // 中心条带吸收剩余空间；中心可向放大方向无限拉伸。
            let xCapTotal = sL_i + sR_i
            let yCapTotal = sT_i + sB_i
            if xCapTotal > 0 { s = min(s, size.width / xCapTotal) }
            if yCapTotal > 0 { s = min(s, size.height / yCapTotal) }
            s = max(s, 0.001)
            // 帽块目标尺寸 = 源帽块 × 统一系数 × 边饰倍数；宽高比与源一致。
            let capW = sL_i * s * band
            let capR = sR_i * s * band
            let capT = sT_i * s * band
            let capB = sB_i * s * band
            // 中心条带目标尺寸，钳到 ≥0（两切线重叠为止，不出现负宽/负高）。
            let centerW = max(0, size.width - capW - capR)
            let centerH = max(0, size.height - capT - capB)
            // 源帽块像素（用于裁剪）。
            let sL_px = sL_i * scale
            let sR_px = sR_i * scale
            let sT_px = sT_i * scale
            let sB_px = sB_i * scale

            // 方向分区：
            // 全部 —— 四条线都切，标准 3×3；
            // 水平 —— 只用上/下横线切三行，整幅一列横向拉宽，左右竖线不参与；
            // 垂直 —— 只用左/右竖线切三列，整幅一行纵向拉高，上下横线不参与。
            let srcX: [CGFloat]
            let dstX: [CGFloat]
            let srcY: [CGFloat]
            let dstY: [CGFloat]
            switch layer.sliceDirection {
            case .all:
                srcX = [0, sL_px, sw - sR_px, sw]
                dstX = [0, capW, capW + centerW, size.width]
                srcY = [0, sT_px, sh - sB_px, sh]
                dstY = [0, capT, capT + centerH, size.height]
            case .horizontal:
                srcX = [0, sw]
                dstX = [0, size.width]
                srcY = [0, sT_px, sh - sB_px, sh]
                dstY = [0, capT, capT + centerH, size.height]
            case .vertical:
                srcX = [0, sL_px, sw - sR_px, sw]
                dstX = [0, capW, capW + centerW, size.width]
                srcY = [0, sh]
                dstY = [0, size.height]
            }

            for row in 0..<(srcY.count - 1) {
                for col in 0..<(srcX.count - 1) {
                    let src = CGRect(
                        x: srcX[col], y: srcY[row],
                        width: srcX[col + 1] - srcX[col],
                        height: srcY[row + 1] - srcY[row]
                    )
                    let dst = CGRect(
                        x: dstX[col], y: dstY[row],
                        width: dstX[col + 1] - dstX[col],
                        height: dstY[row + 1] - dstY[row]
                    )
                    guard src.width >= 1, src.height >= 1,
                          dst.width > 0.1, dst.height > 0.1,
                          let piece = cg.cropping(to: src) else { continue }
                    let pieceImage = Image(
                        uiImage: UIImage(cgImage: piece, scale: image.scale, orientation: .up)
                    )
                    ctx.draw(pieceImage, in: dst)
                }
            }
            }
            .onAppear {
                AppLogger.info("⟐ 九宫卡片目标尺寸", context: [
                    "targetW": String(format: "%.0f", geo.size.width),
                    "targetH": String(format: "%.0f", geo.size.height),
                    "direction": layer.sliceDirection.rawValue,
                    "bandScale": layer.bandScale
                ])
            }
        }
    }
}

private struct InterfaceCardSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let fill: Color
    let paintsCardArtwork: Bool

    @Bindable private var settings = GlobalSettings.shared

    func body(content: Content) -> some View {
        content.modifier(
            InterfaceSurfaceModifier(
                shape: shape,
                fill: fill,
                glassAllowed: settings.interfaceGlassCards,
                paintsCardArtwork: paintsCardArtwork
            )
        )
    }
}

/// Content-layer cards, which Apple's HIG keeps Liquid Glass out of, so they only go
/// glass when the user opts in via 分組卡片.
///
/// `listRowBackground` paints this per row and the list clips it to the card's
/// rounded corners, so the surface is a plain rectangle and the rounding stays the
/// list's job. SwiftUI has no section-level background, and each row's background
/// lives in its own cell, so a section's glass is necessarily one glass per row.
///
/// iOS 26 glass draws a lit rim along every edge of its shape. Drawn per row, that put
/// a bright rim on the bottom of one row and the top of the next — a glowing groove
/// between every pair of rows instead of a hairline (FB-205; `glassEffectUnion` cannot
/// merge them, the rows are in different cells). So the row's glass overhangs the row
/// top and bottom by `DSLayout.interfaceSectionGlassBleed`: the cell clips the
/// overhang, the rims fall outside what is drawn, and adjacent rows read as one
/// continuous surface with the list's own separator between them. This relies on the
/// list clipping each row's background to the row, which iOS 26 and 27 both do.
private struct InterfaceSectionSurfaceModifier: ViewModifier {
    let fill: Color

    @Bindable private var settings = GlobalSettings.shared

    func body(content: Content) -> some View {
        content.listRowBackground(
            Color.clear.modifier(
                InterfaceSurfaceModifier(
                    shape: Rectangle(),
                    fill: fill,
                    glassAllowed: settings.interfaceGlassCards,
                    glassVerticalBleed: DSLayout.interfaceSectionGlassBleed
                )
            )
        )
    }
}

private struct FloatingSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let shape: SurfaceShape
    let fill: Color
    let glowTint: Color?

    func body(content: Content) -> some View {
        content
            // Floating chrome is the functional layer: it follows 毛玻璃 directly,
            // with no extra opt-in.
            .modifier(InterfaceSurfaceModifier(shape: shape, fill: fill, glassAllowed: true))
            .interfaceGlow(in: shape, tint: glowTint)
    }
}

/// iOS 26 has the real thing — `glassEffect`, the same material the system
/// toolbars are made of, so a panel and the toolbar above it match without either
/// being hand-painted. Older systems have no glass; `.regularMaterial` is the
/// closest they offer.
///
/// The `#if compiler` guard mirrors `RSSFeedSearchBar`: the iOS 26 API only exists
/// in the Xcode 26 SDK, and the project still has to compile on older toolchains.
private struct FrostedGlassBackground<SurfaceShape: Shape>: ViewModifier {
    let shape: SurfaceShape
    /// Glass only: the material below has no rim, so it never needs to overhang.
    let verticalBleed: CGFloat

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            if verticalBleed > 0 {
                // The glass needs a view taller than the content: it never draws past
                // its own view's frame, however far its shape's path reaches.
                content.background {
                    Color.clear
                        .glassEffect(.regular, in: shape)
                        .padding(.vertical, -verticalBleed)
                }
            } else {
                content.glassEffect(.regular, in: shape)
            }
        } else {
            content.background(.regularMaterial, in: shape)
        }
        #else
        content.background(.regularMaterial, in: shape)
        #endif
    }
}

extension ActiveAppThemes {
    /// The glow's colour when none is picked in 界面效果: the app theme's accent.
    /// Dynamic like every other themed color, so it follows the appearance at draw time.
    var glowAccent: Color {
        guard isActive else { return DSColor.accent }
        let themes = self
        return Color(uiColor: UIColor { traits in
            themes.theme(for: traits.userInterfaceStyle)?.accent ?? .tintColor
        })
    }
}

private struct InterfaceGlowModifier<SurfaceShape: Shape>: ViewModifier {
    let shape: SurfaceShape
    let tint: Color?

    @Bindable private var settings = GlobalSettings.shared
    /// From the environment, not `AppearanceThemePreset.activeAppThemes`: a global gives
    /// SwiftUI nothing to observe, and this modifier no longer redraws for every setting.
    @Environment(\.appThemes) private var appThemes

    private var intensity: Double {
        settings.interfaceGlowIntensity
    }

    /// The caller's tint, else the colour picked in 界面效果, else the theme's accent.
    private var resolvedTint: Color {
        if let tint { return tint }
        if let picked = settings.interfaceGlowColor {
            return Color(uiColor: AppearanceThemePreset.hex(picked))
        }
        return appThemes.glowAccent
    }

    func body(content: Content) -> some View {
        if intensity <= 0 {
            content
        } else {
            // Two blurred copies of the outline behind the element: a tight dense
            // one for the halo right at the edge, a wide faint one for the bloom.
            // Both sit under the surface, so only what spills past the edge shows.
            content
                .background {
                    glowLayer(
                        radius: DSLayout.interfaceGlowInnerRadius,
                        opacity: DSLayout.interfaceGlowInnerOpacity
                    )
                }
                .background {
                    glowLayer(
                        radius: DSLayout.interfaceGlowOuterRadius,
                        opacity: DSLayout.interfaceGlowOuterOpacity
                    )
                }
        }
    }

    private func glowLayer(radius: CGFloat, opacity: Double) -> some View {
        shape
            .fill(resolvedTint)
            .blur(radius: radius * intensity)
            .opacity(opacity * intensity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#Preview("界面效果 — 浮動表面") {
    ZStack {
        LinearGradient(
            colors: [DSColor.accent.opacity(0.35), DSColor.groupedBackground],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()

        VStack(spacing: DSSpacing.xxl) {
            Text("正文墊在浮動元素後面，檢查毛玻璃是否穿透。")
                .font(DSFont.body)
                .padding(DSSpacing.lg)

            HStack(spacing: DSSpacing.lg) {
                Image(systemName: "play.fill")
                    .font(DSFont.toolbarIconLarge)
                    .frame(width: 48, height: 48)
                    .floatingSurface(in: Circle())

                Text("浮動工具列")
                    .font(DSFont.subheadline)
                    .padding(.horizontal, DSSpacing.xl)
                    .padding(.vertical, DSSpacing.md)
                    .floatingSurface(in: Capsule())
            }
        }
    }
}

/// Both card kinds over a patterned backdrop — a list section and a hand-drawn card,
/// which must look identical for 分組卡片 to read as one setting. Toggle 界面效果 ›
/// 分組卡片 in the running app to see the material switch; the preview deliberately
/// reads the live setting rather than forcing it, so what shows here is what the
/// user's own device shows.
#Preview("界面效果 — 分組卡片") {
    ZStack {
        LinearGradient(
            colors: [DSColor.accent.opacity(0.35), DSColor.groupedBackground],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()

        Form {
            Section {
                Text("List section")
                    .font(DSFont.body)
                Text("第二列，檢查列與列之間的接縫")
                    .font(DSFont.body)
            } footer: {
                Text("玻璃取樣的是卡片背後的內容，純色主題下與不透明卡片幾乎無異。")
                    .dsSectionFooter()
            }
            .interfaceSectionSurface()

            // The 外觀主題 pattern: a card drawn by the view, not by the list. It has
            // to match the section above at every setting.
            Section {
                Text("自繪卡片")
                    .font(DSFont.body)
                    .padding(.horizontal, DSSpacing.lg)
                    .padding(.vertical, DSSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .interfaceCardSurface(
                        in: RoundedRectangle(cornerRadius: DSRadius.xl, style: .continuous)
                    )
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        .softScrollEdges()
        .scrollContentBackground(.hidden)
    }
}
