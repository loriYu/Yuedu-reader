import SwiftUI
import UIKit

/// 外觀主題 › 書架卡片背景: the user-authored artwork, fill, border and corner
/// radius behind each bookshelf card. Overrides the theme's own card artwork.
///
/// Base version keeps one artwork and one fill/border pair for both appearances;
/// the light and dark layers are written together.
struct AppearanceCardBackgroundView: View {
    @Bindable private var settings = GlobalSettings.shared
    @Environment(\.colorScheme) private var colorScheme
    @State private var importFailure: String?
    @State private var showSliceEditor = false

    /// The layer in force for the on-screen appearance (light/dark shared in base).
    /// Edits write back to the selected theme's own card background.
    private var layer: AppearanceCardBackgroundLayer {
        settings.appearanceCardBackground?.layer(for: colorScheme == .dark ? .dark : .light)
            ?? AppearanceCardBackgroundLayer()
    }

    var body: some View {
        Form {
            Section {
                previewCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } footer: {
                Text(localized("書架卡片背景預覽"))
                    .dsSectionFooter()
            }

            Section {
                imagePickerRow
            } header: {
                Text(localized("卡片背景圖"))
                    .foregroundStyle(DSColor.textSecondary)
            }
            if layer.imageFileName != nil {
                Section {
                    SettingsSliderRow(
                        title: localized("圖片不透明度"),
                        systemImage: "drop.halffull",
                        valueText: opacityPercent(layer.imageOpacity),
                        value: imageOpacityBinding,
                        range: 0...1,
                        step: 0.05
                    )
                    Picker(selection: modeBinding) {
                        Text(localized("拉伸")).tag(AppearanceCardBackgroundLayer.Mode.stretch)
                        Text(localized("居中裁切")).tag(AppearanceCardBackgroundLayer.Mode.cover)
                        Text(localized("9-Slice 拉伸")).tag(AppearanceCardBackgroundLayer.Mode.nineSlice)
                    } label: {
                        Text(localized("背景圖適配"))
                            .foregroundStyle(DSColor.textPrimary)
                    }
                    if layer.mode == .nineSlice {
                        Button {
                            showSliceEditor = true
                        } label: {
                            LabeledContent {
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(DSColor.textSecondary)
                            } label: {
                                Text(localized("9-Slice 拉伸區域"))
                                    .foregroundStyle(DSColor.textPrimary)
                            }
                        }
                    }
                }
            }

            Section {
                ColorPicker(selection: fillColorBinding, supportsOpacity: false) {
                    Text(localized("填充色"))
                        .foregroundStyle(DSColor.textPrimary)
                }
                SettingsSliderRow(
                    title: localized("填充透明度"),
                    systemImage: "paintbrush",
                    valueText: opacityPercent(layer.fillOpacity),
                    value: fillOpacityBinding,
                    range: 0...1,
                    step: 0.05
                )
                SettingsSliderRow(
                    title: localized("卡片底色透明度"),
                    systemImage: "rectangle.bottomhalf.filled",
                    valueText: opacityPercent(settings.bookshelfCardFillOpacity),
                    value: $settings.bookshelfCardFillOpacity,
                    range: GlobalSettings.bookshelfCardFillOpacityRange,
                    step: 0.05
                )
            }

            Section {
                Toggle(isOn: borderEnabledBinding) {
                    Text(localized("顯示邊框"))
                        .foregroundStyle(DSColor.textPrimary)
                }
                ColorPicker(selection: borderColorBinding, supportsOpacity: false) {
                    Text(localized("邊框顏色"))
                        .foregroundStyle(DSColor.textPrimary)
                }
                .disabled(!borderEnabledBinding.wrappedValue)
                SettingsSliderRow(
                    title: localized("邊框粗細"),
                    systemImage: "rectangle.inset.filled",
                    valueText: borderWidthText,
                    value: borderWidthBinding,
                    range: 0...12,
                    step: 0.5,
                    isEnabled: borderEnabledBinding.wrappedValue
                )
                SettingsSliderRow(
                    title: localized("邊框透明度"),
                    systemImage: "circle.dashed",
                    valueText: opacityPercent(layer.borderOpacity),
                    value: borderOpacityBinding,
                    range: 0...1,
                    step: 0.05,
                    isEnabled: borderEnabledBinding.wrappedValue
                )
            }

            Section {
                SettingsSliderRow(
                    title: localized("卡片圓角"),
                    systemImage: "roundedrectangle",
                    valueText: cornerRadiusText,
                    value: $settings.bookshelfCardCornerRadius,
                    range: GlobalSettings.bookshelfCardCornerRadiusRange,
                    step: 1
                )
            } footer: {
                Text(localized("書架卡片外框的圓角，與封面裁切圓角分開。"))
                    .dsSectionFooter()
            }

            Section {
                SettingsSliderRow(
                    title: localized("卡片宽度"),
                    systemImage: "rectangle.split.3x1",
                    valueText: opacityPercent(settings.bookshelfCardWidthRatio),
                    value: $settings.bookshelfCardWidthRatio,
                    range: GlobalSettings.bookshelfCardWidthRatioRange,
                    step: 0.05
                )
                SettingsSliderRow(
                    title: localized("左右內邊距"),
                    systemImage: "arrow.left.and.right",
                    valueText: paddingText(settings.bookshelfCardHorizontalPadding),
                    value: $settings.bookshelfCardHorizontalPadding,
                    range: GlobalSettings.bookshelfCardPaddingRange,
                    step: 1
                )
                SettingsSliderRow(
                    title: localized("上下內邊距"),
                    systemImage: "arrow.up.and.down",
                    valueText: paddingText(settings.bookshelfCardVerticalPadding),
                    value: $settings.bookshelfCardVerticalPadding,
                    range: GlobalSettings.bookshelfCardPaddingRange,
                    step: 1
                )
            } footer: {
                Text(localized("卡片內容與邊緣的最小距離。"))
                    .dsSectionFooter()
            }

            Section {
                Picker(selection: $settings.bookshelfIntroLineLimit) {
                    Text(localized("全部")).tag(0)
                    Text("1").tag(1)
                    Text("2").tag(2)
                    Text("3").tag(3)
                    Text("4").tag(4)
                } label: {
                    Text(localized("簡介行數"))
                        .foregroundStyle(DSColor.textPrimary)
                }
            } footer: {
                Text(localized("書架卡片上作品簡介顯示的行數；選「全部」則不截斷。"))
                    .dsSectionFooter()
            }
        }
        .softScrollEdges()
        .scrollContentBackground(.hidden)
        .navigationTitle(localized("卡片背景"))
        .toolbarTitleDisplayMode(.inline)
        .themedAppSurface(for: .settings)
        .sheet(isPresented: $showSliceEditor) {
            SliceEditorSheet(
                layer: layer,
                globalPadX: settings.bookshelfCardHorizontalPadding,
                globalPadY: settings.bookshelfCardVerticalPadding,
                onApply: { next in
                    updateLayer { $0 = next }
                })
        }
        .alert(
            localized("匯入失敗"),
            isPresented: Binding(
                get: { importFailure != nil },
                set: { if !$0 { importFailure = nil } }
            )
        ) {
            Button(localized("確定"), role: .cancel) {}
        } message: {
            Text(importFailure ?? "")
        }
    }

    // MARK: - Picture

    private var imagePickerRow: some View {
        let fileName = layer.imageFileName
        return ImageSourcePickerButton(
            accessibilityTitle: localized("卡片背景圖"),
            extraActions: fileName == nil ? [] : [
                ImageSourcePickerAction(
                    title: localized("移除卡片背景圖"),
                    systemImage: "trash",
                    isDestructive: true,
                    action: { settings.clearCustomCardBackgroundImage() }
                )
            ],
            onPick: handlePick
        ) {
            LabeledContent {
                if let fileName,
                   let image = AppearanceCardBackgroundImageStore.shared.image(fileName: fileName) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous)
                                .stroke(DSColor.border, lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)
                } else {
                    Text(localized("選擇"))
                        .foregroundStyle(DSColor.textSecondary)
                }
            } label: {
                Text(localized("卡片背景圖"))
                    .foregroundStyle(DSColor.textPrimary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func handlePick(_ result: Result<PickedImageSource, PickedImageError>) {
        do {
            switch result {
            case .success(.data(let data)):
                try settings.importCustomCardBackgroundImage(data: data)
            case .success(.file(let url)):
                try settings.importCustomCardBackgroundImage(from: url)
            case .failure(let error):
                importFailure = localized(error.messageKey)
            }
        } catch let error as AppearanceCardBackgroundImageError {
            importFailure = localized(error.messageKey)
        } catch {
            AppLogger.error("⟐ card background picture import failed", error: error)
            importFailure = localized("無法讀取圖片。")
        }
    }

    // MARK: - Layer bindings

    private func updateLayer(_ mutate: (inout AppearanceCardBackgroundLayer) -> Void) {
        var card = settings.appearanceCardBackground ?? AppearanceCardBackground()
        var light = card.light
        var dark = card.dark
        mutate(&light)
        mutate(&dark)
        card = AppearanceCardBackground(isEnabled: true, light: light, dark: dark)
        settings.appearanceCardBackground = card.isEmpty ? nil : card
    }

    private var imageOpacityBinding: Binding<Double> {
        Binding(
            get: { layer.imageOpacity },
            set: { newValue in updateLayer { $0.imageOpacity = newValue } }
        )
    }

    private var fillOpacityBinding: Binding<Double> {
        Binding(
            get: { layer.fillOpacity },
            set: { newValue in updateLayer { $0.fillOpacity = newValue } }
        )
    }

    private var borderWidthBinding: Binding<Double> {
        Binding(
            get: { layer.borderWidth },
            set: { newValue in updateLayer { $0.borderWidth = newValue } }
        )
    }

    private var borderOpacityBinding: Binding<Double> {
        Binding(
            get: { layer.borderOpacity },
            set: { newValue in updateLayer { $0.borderOpacity = newValue } }
        )
    }

    private var borderEnabledBinding: Binding<Bool> {
        Binding(
            get: { layer.borderEnabled ?? (layer.borderWidth > 0) },
            set: { newValue in updateLayer { $0.borderEnabled = newValue } }
        )
    }

    private var modeBinding: Binding<AppearanceCardBackgroundLayer.Mode> {
        Binding(
            get: { layer.mode },
            set: { newValue in updateLayer { $0.mode = newValue } }
        )
    }

    private var fillColorBinding: Binding<Color> {
        Binding(
            get: {
                if let hex = layer.fillHex {
                    return Color(uiColor: AppearanceThemePreset.hex(hex))
                }
                return DSColor.surface
            },
            set: { value in
                updateLayer { $0.fillHex = UIColor(value).rgbHex }
            }
        )
    }

    private var borderColorBinding: Binding<Color> {
        Binding(
            get: {
                if let hex = layer.borderHex {
                    return Color(uiColor: AppearanceThemePreset.hex(hex))
                }
                return DSColor.border
            },
            set: { value in
                updateLayer { $0.borderHex = UIColor(value).rgbHex }
            }
        )
    }

    // MARK: - Value text

    private func opacityPercent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    private var borderWidthText: String {
        String(format: "%.1f pt", layer.borderWidth)
    }

    private var cornerRadiusText: String {
        String(format: "%d pt", Int(settings.bookshelfCardCornerRadius.rounded()))
    }

    private func paddingText(_ value: Double) -> String {
        String(format: "%d pt", Int(value.rounded()))
    }

    // MARK: - Preview

    private var previewCard: some View {
        HStack(spacing: DSSpacing.md) {
            RoundedRectangle(cornerRadius: DSRadius.sm, style: .continuous)
                .fill(DSColor.textPrimary.opacity(0.12))
                .frame(width: 40, height: 56)
            VStack(alignment: .leading, spacing: DSSpacing.xs) {
                Text(localized("書名樣例"))
                    .font(DSFont.headline)
                    .foregroundStyle(DSColor.textPrimary)
                Text(localized("作者樣例"))
                    .font(DSFont.footnote)
                    .foregroundStyle(DSColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(DSSpacing.md)
        .frame(maxWidth: .infinity)
        .frame(height: 120)
        .interfaceCardSurface(
            in: RoundedRectangle(cornerRadius: settings.bookshelfCardCornerRadius, style: .continuous),
            paintsCardArtwork: true
        )
        .padding(.horizontal, DSSpacing.sm)
    }
}

private struct SliceEditorSheet: View {
    let layer: AppearanceCardBackgroundLayer
    let globalPadX: Double
    let globalPadY: Double
    let onApply: (AppearanceCardBackgroundLayer) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var slices: ReaderStyleImageSlices
    @State private var direction: AppearanceCardBackgroundLayer.SliceDirection
    @State private var bandScale: Double
    @State private var padTop: Double
    @State private var padBottom: Double
    @State private var padLeft: Double
    @State private var padRight: Double
    /// Index order: top, bottom, left, right. True once the user edits that side;
    /// untouched sides write back nil and keep following the global card padding.
    @State private var padEdited: [Bool]

    init(layer: AppearanceCardBackgroundLayer,
         globalPadX: Double,
         globalPadY: Double,
         onApply: @escaping (AppearanceCardBackgroundLayer) -> Void) {
        self.layer = layer
        self.globalPadX = globalPadX
        self.globalPadY = globalPadY
        self.onApply = onApply
        _slices = State(initialValue: ReaderStyleImageSlices(
            top: layer.sliceTop, right: layer.sliceRight, bottom: layer.sliceBottom, left: layer.sliceLeft))
        _direction = State(initialValue: layer.sliceDirection)
        _bandScale = State(initialValue: layer.bandScale)
        _padTop = State(initialValue: layer.padTop ?? globalPadY)
        _padBottom = State(initialValue: layer.padBottom ?? globalPadY)
        _padLeft = State(initialValue: layer.padLeft ?? globalPadX)
        _padRight = State(initialValue: layer.padRight ?? globalPadX)
        _padEdited = State(initialValue: [layer.padTop != nil, layer.padBottom != nil,
                                         layer.padLeft != nil, layer.padRight != nil])
    }

    private var image: UIImage? {
        guard let name = layer.imageFileName else { return nil }
        return AppearanceCardBackgroundImageStore.shared.image(fileName: name)
    }

    private var copy: AppearanceCardBackgroundLayer {
        var copy = layer
        // 拖拽绿线/圆点可绕过滑块范围直接写 slices，写回前按模型口径兜底钳制：
        // 单边帽块上限 1.0，对侧合计由模型 balanced 再留 2% 中心带，整图不压成一团。
        let cap: (Double) -> Double = { min(max($0.isFinite ? $0 : 0, 0), AppearanceCardBackgroundLayer.maxSingle) }
        copy.sliceTop = cap(slices.top)
        copy.sliceBottom = cap(slices.bottom)
        copy.sliceLeft = cap(slices.left)
        copy.sliceRight = cap(slices.right)
        copy.sliceDirection = direction
        copy.bandScale = min(max(bandScale.isFinite ? bandScale : 1, 0.2), 1.5)
        let pad: (Double) -> Double = { min(max($0.isFinite ? $0 : 0, 0), 32) }
        copy.padTop = padEdited[0] ? pad(padTop) : nil
        copy.padBottom = padEdited[1] ? pad(padBottom) : nil
        copy.padLeft = padEdited[2] ? pad(padLeft) : nil
        copy.padRight = padEdited[3] ? pad(padRight) : nil
        return copy
    }

    private var percent: (Double) -> String {
        { v in "\(Int((v * 100).rounded()))%" }
    }

    private func padBinding(_ index: Int,
                            get: @escaping () -> Double,
                            set: @escaping (Double) -> Void) -> Binding<Double> {
        Binding(
            get: get,
            set: { newValue in
                set(newValue)
                padEdited[index] = true
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                // 内容边距：文字安全区（橙框）+ 边框花纹粗细（边饰大小）。
                Section {
                    if let image {
                        ContentPaddingFrameEditor(
                            image: image,
                            padTop: $padTop, padBottom: $padBottom,
                            padLeft: $padLeft, padRight: $padRight,
                            markEdited: { padEdited[$0] = true }
                        )
                    } else {
                        Text("暂无背景图")
                            .foregroundStyle(DSColor.textSecondary)
                            .frame(maxWidth: .infinity, maxHeight: 200)
                    }
                    SettingsSliderRow(
                        title: "上边距", systemImage: "arrow.up",
                        valueText: paddingText(padTop), value: padBinding(0, get: { padTop }, set: { padTop = $0 }),
                        range: 0...32, step: 1
                    )
                    SettingsSliderRow(
                        title: "下边距", systemImage: "arrow.down",
                        valueText: paddingText(padBottom), value: padBinding(1, get: { padBottom }, set: { padBottom = $0 }),
                        range: 0...32, step: 1
                    )
                    SettingsSliderRow(
                        title: "左边距", systemImage: "arrow.left",
                        valueText: paddingText(padLeft), value: padBinding(2, get: { padLeft }, set: { padLeft = $0 }),
                        range: 0...32, step: 1
                    )
                    SettingsSliderRow(
                        title: "右边距", systemImage: "arrow.right",
                        valueText: paddingText(padRight), value: padBinding(3, get: { padRight }, set: { padRight = $0 }),
                        range: 0...32, step: 1
                    )
                    SettingsSliderRow(
                        title: "边饰大小", systemImage: "square.dashed",
                        valueText: percent(bandScale),
                        value: Binding(
                            get: { bandScale },
                            set: { bandScale = $0 }
                        ),
                        range: 0.2...1.5, step: 0.05
                    )
                } header: {
                    Text("內容邊距")
                } footer: {
                    Text("橙框是卡片內文字與圖標能佔的安全區；邊飾大小控制原圖在卡片上的顯示比例，越小邊框花紋越細。")
                }

                // 拉伸位置：绿线帽块 + 方向分段。
                Section {
                    Picker(selection: $direction) {
                        Text("全部").tag(AppearanceCardBackgroundLayer.SliceDirection.all)
                        Text("水平").tag(AppearanceCardBackgroundLayer.SliceDirection.horizontal)
                        Text("垂直").tag(AppearanceCardBackgroundLayer.SliceDirection.vertical)
                    } label: {
                        Text("拉伸位置")
                    }
                    if let image {
                        NineSliceGuideEditor(image: image, slices: $slices)
                    }
                    SettingsSliderRow(
                        title: "上切線", systemImage: "line.horizontal",
                        valueText: percent(slices.top), value: sliceBinding(\.top),
                        range: 0...AppearanceCardBackgroundLayer.maxSingle, step: 0.01
                    )
                    SettingsSliderRow(
                        title: "下切線", systemImage: "line.horizontal",
                        valueText: percent(slices.bottom), value: sliceBinding(\.bottom),
                        range: 0...AppearanceCardBackgroundLayer.maxSingle, step: 0.01
                    )
                    SettingsSliderRow(
                        title: "左切線", systemImage: "line.vertical",
                        valueText: percent(slices.left), value: sliceBinding(\.left),
                        range: 0...AppearanceCardBackgroundLayer.maxSingle, step: 0.01
                    )
                    SettingsSliderRow(
                        title: "右切線", systemImage: "line.vertical",
                        valueText: percent(slices.right), value: sliceBinding(\.right),
                        range: 0...AppearanceCardBackgroundLayer.maxSingle, step: 0.01
                    )
                } footer: {
                    Text("綠線圍出的範圍會被拉長，線外四角與四邊原樣保留；放在沒有圖案的空白處，花紋才不會變形。")
                }
            }
            .navigationTitle("9-Slice 拉伸")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") {
                        slices = ReaderStyleImageSlices(top: 0, right: 0, bottom: 0, left: 0)
                        direction = .all
                        bandScale = 1
                        padTop = globalPadY
                        padBottom = globalPadY
                        padLeft = globalPadX
                        padRight = globalPadX
                        padEdited = [false, false, false, false]
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") {
                        onApply(copy)
                        dismiss()
                    }
                }
            }
        }
    }

    private func sliceBinding(_ keyPath: WritableKeyPath<ReaderStyleImageSlices, Double>) -> Binding<Double> {
        Binding(
            get: { slices[keyPath: keyPath] },
            set: { slices[keyPath: keyPath] = $0 }
        )
    }

    private func paddingText(_ value: Double) -> String {
        String(format: "%d pt", Int(value.rounded()))
    }
}

/// 橙色内容安全区预览：在背景图上画内缩橙框，四边与四角圆点可拖拽调整四向边距。
private struct ContentPaddingFrameEditor: View {
    let image: UIImage
    @Binding var padTop: Double
    @Binding var padBottom: Double
    @Binding var padLeft: Double
    @Binding var padRight: Double
    let markEdited: (Int) -> Void

    private static let height: CGFloat = 200
    private static let space = "content-padding-frame"
    private static let handle: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let frame = NineSliceGuideEditor.fittedRect(for: image.size, in: proxy.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .accessibilityHidden(true)
                // 内缩橙框：pt 按预览 1:1 映射。
                let inset = CGRect(
                    x: frame.minX + padLeft,
                    y: frame.minY + padTop,
                    width: max(0, frame.width - padLeft - padRight),
                    height: max(0, frame.height - padTop - padBottom)
                )
                Rectangle()
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: inset.width, height: inset.height)
                    .offset(x: inset.minX, y: inset.minY)
                // 四角圆点。
                ForEach(Array(Corner.allCases), id: \.self) { corner in
                    Circle()
                        .fill(Color.orange)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .frame(width: Self.handle, height: Self.handle)
                        .position(corner.point(in: inset))
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                                .onChanged { drag in
                                    dragCorner(corner, translation: drag.translation, in: frame)
                                }
                        )
                }
            }
            .coordinateSpace(name: Self.space)
        }
        .frame(height: Self.height)
        .padding(.vertical, DSSpacing.sm)
    }

    private func dragCorner(_ corner: Corner, translation: CGSize, in frame: CGRect) {
        switch corner {
        case .topLeft:
            padTop = clamp(padTop - translation.height)
            padLeft = clamp(padLeft - translation.width)
            markEdited(0); markEdited(2)
        case .topRight:
            padTop = clamp(padTop - translation.height)
            padRight = clamp(padRight + translation.width)
            markEdited(0); markEdited(3)
        case .bottomLeft:
            padBottom = clamp(padBottom + translation.height)
            padLeft = clamp(padLeft - translation.width)
            markEdited(1); markEdited(2)
        case .bottomRight:
            padBottom = clamp(padBottom + translation.height)
            padRight = clamp(padRight + translation.width)
            markEdited(1); markEdited(3)
        }
    }

    private func clamp(_ value: Double) -> Double {
        min(max(value, 0), 32)
    }

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        func point(in rect: CGRect) -> CGPoint {
            switch self {
            case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
            case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
            case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
            case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
            }
        }
    }
}

#Preview {
    NavigationStack {
        AppearanceCardBackgroundView()
    }
}
