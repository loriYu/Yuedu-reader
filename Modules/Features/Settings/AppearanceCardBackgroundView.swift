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

    /// The layer in force for the on-screen appearance (light/dark shared in base).
    private var layer: AppearanceCardBackgroundLayer {
        settings.customCardBackground?.layer(for: colorScheme == .dark ? .dark : .light)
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
                        Text(localized("9-Slice 拉伸")).tag(AppearanceCardBackgroundLayer.Mode.nineSlice)
                    } label: {
                        Text(localized("背景圖適配"))
                            .foregroundStyle(DSColor.textPrimary)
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
        }
        .softScrollEdges()
        .scrollContentBackground(.hidden)
        .navigationTitle(localized("卡片背景"))
        .toolbarTitleDisplayMode(.inline)
        .themedAppSurface(for: .settings)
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
        var card = settings.customCardBackground ?? AppearanceCardBackground()
        var light = card.light
        var dark = card.dark
        mutate(&light)
        mutate(&dark)
        card = AppearanceCardBackground(isEnabled: true, light: light, dark: dark)
        settings.customCardBackground = card.isEmpty ? nil : card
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

#Preview {
    NavigationStack {
        AppearanceCardBackgroundView()
    }
}
