import SwiftUI

// ============================================================================
// 语言设置预览：设置页直接嵌入的语言切换列表（内嵌在滚动卡片里，自带圆角）。
// 选择即时生效：LocalizationStore 是 @Observable，改一处全 App 跟着变。
// ============================================================================

/// 语言切换列表。store 默认取共享单例，外部可注入以便测试。
struct LanguageSettingsPreview: View {
    @Bindable var store: LocalizationStore

    init(store: LocalizationStore = .shared) {
        self.store = store
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(L10nLang.allCases) { lang in
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        store.set(lang)
                    }
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        Image(systemName: lang.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.brandBlue)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lang.displayName)
                                .font(Theme.display(.subheadline, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(lang.subtitle)
                                .font(Theme.display(.caption2))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.Space.sm)
                        if store.current == lang {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.brandBlue)
                        }
                    }
                    .padding(.horizontal, Theme.Space.md)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                if lang != L10nLang.allCases.last {
                    Divider().padding(.leading, Theme.Space.md + 26)
                }
            }
        }
        .glassRow(cornerRadius: Theme.Radius.control)
    }
}

private extension L10nLang {
    /// 列表副标题：这一项实际会用哪种语言
    var subtitle: String {
        switch self {
        case .system: return L10n.systemDefault() == .english ? "Follow iPhone (English)" : "跟随 iPhone（简体中文）"
        case .zhHans: return "界面与文案使用简体中文"
        case .english: return "Interface and copy in English"
        }
    }

    /// 列表图标
    var symbol: String {
        switch self {
        case .system: return "iphone.gen3"
        case .zhHans: return "character.textbox.zh"
        case .english: return "character.textbox.en"
        }
    }
}

#Preview {
    LanguageSettingsPreview()
        .padding()
}