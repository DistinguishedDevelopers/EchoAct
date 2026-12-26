import SwiftUI

@MainActor
@Observable
final class QuickActionSelection {
    var selectedIndex: Int = -1
    var actionCount: Int = 0
    var displayText: String = ""
    var historyPosition: String?
    /// Rows that cannot run right now (e.g. LLM actions without a provider); navigation skips them.
    var disabledIndexes: Set<Int> = []

    func moveUp() { move(by: -1) }
    func moveDown() { move(by: 1) }

    private func move(by step: Int) {
        guard actionCount > 0 else { return }
        var index = selectedIndex
        for _ in 0..<actionCount {
            if index < 0 { index = step > 0 ? 0 : actionCount - 1 }
            else { index = (index + step + actionCount) % actionCount }
            if !disabledIndexes.contains(index) {
                selectedIndex = index
                return
            }
        }
    }
}

struct QuickActionView: View {
    let customActions: [CustomAction]
    let selection: QuickActionSelection
    let onAction: (String) -> Void
    let onDismiss: () -> Void
    /// Whether an LLM provider is configured; custom actions need one.
    var hasLLMProvider = true
    var onSetupLLM: (() -> Void)?

    private var allActions: [(mode: String, label: String, icon: String)] {
        var actions: [(String, String, String)] = [
            ("dictation", "Insert as-is", "text.cursor"),
            ("appleTranslate", "Apple Translate", "globe"),
        ]
        for action in customActions {
            actions.append((action.id.uuidString, action.name, "bolt.fill"))
        }
        // Reading aloud needs no LLM; the menu stays open so it can be repeated or slowed down.
        actions.append((QuickActionPanelController.speakMode, "Read aloud", "speaker.wave.2.fill"))
        actions.append((QuickActionPanelController.speakSlowMode, "Read slowly", "tortoise.fill"))
        return actions
    }

    /// Only the built-in "insert" and Apple Translate rows work without an LLM provider.
    private func isDisabled(_ mode: String) -> Bool {
        !hasLLMProvider && mode != "dictation" && mode != "appleTranslate"
            && mode != QuickActionPanelController.speakMode && mode != QuickActionPanelController.speakSlowMode
    }

    var body: some View {
        let actions = allActions
        VStack(alignment: .leading, spacing: 8) {
            Text(selection.displayText)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            if let position = selection.historyPosition {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 9))
                    Text(position)
                        .font(.system(size: 9))
                }
                .foregroundStyle(.secondary)
            }

            Divider()

            VStack(spacing: 2) {
                ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                    quickActionRow(
                        label: action.label,
                        icon: action.icon,
                        mode: action.mode,
                        index: index,
                        isSelected: selection.selectedIndex == index
                    )
                }
            }

            if !hasLLMProvider, !customActions.isEmpty {
                Button {
                    onSetupLLM?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 10))
                        Text("Set up an LLM provider to use your actions…")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }

            HStack(spacing: 12) {
                Text("\u{2191}\u{2193} actions  \u{2190}\u{2192} history  \u{21B5} select  esc dismiss")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(10)
        .frame(width: 240)
        .background(.thickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.2), radius: 12, x: 0, y: 4)
        .onAppear {
            selection.actionCount = actions.count
            selection.disabledIndexes = Set(actions.indices.filter { isDisabled(actions[$0].mode) })
        }
    }

    private func quickActionRow(label: String, icon: String, mode: String, index: Int, isSelected: Bool) -> some View {
        let shortcutKeys = QuickActionPanelController.shortcutLabels
        let shortcut = QuickActionPanelController.fixedShortcutLabels[mode] ?? (index < shortcutKeys.count ? shortcutKeys[index] : nil)
        let disabled = isDisabled(mode)

        return Button {
            if !disabled { onAction(mode) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 12))
                Spacer()
                if disabled {
                    Text("Needs an LLM provider")
                        .font(.system(size: 9))
                } else if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? .white.opacity(0.7) : .primary.opacity(0.3))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 3)
                                .fill(isSelected ? Color.white.opacity(0.2) : Color.primary.opacity(0.06))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? .white : .primary)
        .opacity(disabled ? 0.4 : 1)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
        .onHover { hovering in
            if hovering, !disabled {
                selection.selectedIndex = index
            }
        }
    }
}
