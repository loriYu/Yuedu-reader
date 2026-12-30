import Foundation
import SwiftUI
import Testing
@testable import yuedu_app

/// 外觀主題's 淺色／深色 tab mirrors the reader's mode: the outer appearance and the reader
/// stay in step, following the device baseline with a hand-picked temporary override.
@Suite("Appearance light and dark slots", .serialized)
@MainActor
struct AppearanceSlotTabTests {
    private let settings = GlobalSettings.shared

    private func restoringAppearance(_ body: () throws -> Void) rethrows {
        let followsSystem = settings.appearanceFollowsSystem
        let separate = settings.appearanceUsesSeparateDarkTheme
        let followReader = settings.readerFollowSystemTheme
        let darkMode = settings.readerDarkMode
        let binds = settings.appearanceBindReaderTheme
        defer {
            settings.appearanceFollowsSystem = followsSystem
            settings.appearanceUsesSeparateDarkTheme = separate
            settings.appearanceBindReaderTheme = binds
            settings.readerFollowSystemTheme = followReader
            settings.readerDarkMode = darkMode
        }
        try body()
    }

    @Test("following the device, the window wears the system scheme")
    func followsTheDeviceScheme() {
        restoringAppearance {
            settings.appearanceBindReaderTheme = false
            settings.readerFollowSystemTheme = true
            settings.readerDarkMode = false
            #expect(settings.appearanceWindowColorScheme == nil)
            #expect(settings.effectiveAppearanceColorScheme(systemColorScheme: .light) == .light)
            #expect(settings.effectiveAppearanceColorScheme(systemColorScheme: .dark) == .dark)
            #expect(settings.appearanceSlotOnTab(windowColorScheme: .dark) == .dark)
        }
    }

    @Test("a reader dark override mirrors onto the outer appearance")
    func readerDarkOverrideMirrorsOutward() {
        restoringAppearance {
            settings.appearanceBindReaderTheme = false
            settings.readerFollowSystemTheme = false
            settings.readerDarkMode = true
            #expect(settings.appearanceWindowColorScheme == .dark)
            #expect(settings.effectiveAppearanceColorScheme(systemColorScheme: .light) == .dark)
            #expect(settings.appearanceSlotOnTab(windowColorScheme: .light) == .dark)
        }
    }

    @Test("the outer tab hand-picks the reader's override")
    func outerTabPicksReaderOverride() {
        restoringAppearance {
            settings.appearanceBindReaderTheme = false
            settings.readerFollowSystemTheme = true
            settings.readerDarkMode = false
            // System is light; pick dark on the outer tab.
            settings.pickAppearanceSlot(.dark, deviceIsDark: false)
            #expect(settings.readerDarkMode == true)
            #expect(!settings.readerFollowSystemTheme)
            #expect(settings.appearanceWindowColorScheme == .dark)
            #expect(settings.appearanceSlotOnTab(windowColorScheme: .light) == .dark)
        }
    }

    @Test("picking the device's own scheme recovers following the device")
    func pickingDeviceSchemeRecoversFollow() {
        restoringAppearance {
            settings.appearanceBindReaderTheme = false
            settings.readerFollowSystemTheme = false
            settings.readerDarkMode = true
            // System is light; pick light back on the outer tab.
            settings.pickAppearanceSlot(.light, deviceIsDark: false)
            #expect(settings.readerFollowSystemTheme)
            #expect(settings.readerDarkMode == false)
            #expect(settings.appearanceWindowColorScheme == nil)
        }
    }

    @Test("a theme imported while the dark slot is on screen lands in the dark slot")
    func anImportLandsInTheSlotOnScreen() throws {
        let savedThemes = settings.customAppearanceThemes
        let savedLight = settings.appearanceThemeID
        let savedDark = settings.appearanceDarkThemeID
        let savedSeparate = settings.appearanceUsesSeparateDarkTheme
        let savedOnScreen = settings.appearanceOnScreen
        defer {
            settings.appearanceThemeID = savedLight
            settings.appearanceDarkThemeID = savedDark
            settings.customAppearanceThemes = savedThemes
            settings.appearanceUsesSeparateDarkTheme = savedSeparate
            settings.appearanceOnScreen = savedOnScreen
        }
        settings.appearanceUsesSeparateDarkTheme = true
        settings.appearanceOnScreen = .dark
        settings.appearanceThemeID = GlobalSettings.defaultAppearanceThemeID
        settings.appearanceDarkThemeID = GlobalSettings.defaultAppearanceThemeID
        let data = try JSONEncoder().encode(AppearanceThemeCollectionFile(themes: [
            AppearanceThemeExportFile(customTheme: AppearanceCustomTheme(
                name: "Slot Fixture", backgroundHex: 0xF4F8F7, textHex: 0x1E2B28,
                barHex: 0xE6EFED, accentHex: 0x5BC8C0, dialogueHex: 0x3A6B66
            )),
        ]))

        let summary = try settings.importAppearanceCustomization(from: data)
        let imported = try #require(settings.customAppearanceThemes.last)
        #expect(settings.appearanceDarkThemeID == imported.id)
        #expect(settings.appearanceThemeID == GlobalSettings.defaultAppearanceThemeID)
        #expect(settings.onScreenAppearanceThemeID == imported.id)
        #expect(summary.selectedThemeID == imported.id)

        // Light on screen: the light slot, as it always was.
        settings.appearanceOnScreen = .light
        let again = try settings.importAppearanceCustomization(from: data)
        let second = try #require(settings.customAppearanceThemes.last)
        #expect(settings.appearanceThemeID == second.id)
        #expect(settings.appearanceDarkThemeID == imported.id)
        #expect(again.selectedThemeID == second.id)
    }
}
