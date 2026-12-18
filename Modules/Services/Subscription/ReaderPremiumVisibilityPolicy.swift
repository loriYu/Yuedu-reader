import Foundation

/// Visibility rules for reader customization surfaces that should not be
/// discoverable until the single Yuedu Pro entitlement is active.
struct ReaderPremiumVisibilityPolicy {
    let isProActive: Bool

    // 侧载自用包：外观/笔记/字体/气泡等 Pro 功能全部放行；AI 入口隐藏（AI 整块移除）。
    var showsReaderDecoration: Bool { true }
    var showsBottomTabCustomization: Bool { true }
    var showsBackgroundImageImport: Bool { true }
    var showsLayoutPresetImport: Bool { true }
    var showsTouchZoneEditor: Bool { true }

    /// 新增／編輯段落筆記。
    var allowsParagraphNoteEditing: Bool { true }

    var allowsAI: Bool { false }

    var allowsFontImport: Bool { true }

    var showsAISelectionActions: Bool { false }

    func showsCommentBubbleSettings(hasParagraphReviews: Bool) -> Bool {
        hasParagraphReviews
    }

    func usesAppCommentList(setting: Bool) -> Bool {
        setting
    }
}
