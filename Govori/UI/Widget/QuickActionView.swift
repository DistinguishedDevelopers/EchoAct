import SwiftUI

@MainActor
@Observable
final class QuickActionSelection {
    var selectedIndex: Int = -1
    var actionCount: Int = 0
    var displayText: String = ""
    var historyPosition: String?

    func moveUp() {
        if selectedIndex <= 0 {
            selectedIndex = actionCount - 1
        } else {
            selectedIndex -= 1
        }
    }

    func moveDown() {
        if selectedIndex >= actionCount - 1 {
            selectedIndex = 0
        } else {
            selectedIndex += 1
        }
    }
}

struct QuickActionView: View {
    let customActions: [CustomAction]
    let selection: QuickActionSelection
    let onAction: (String) -> Void
    let onDismiss: () -> Void

    private var allActions: [(mode: String, label: String, icon: String)] {
        var actions: [(String, String, String)] = [
            ("dictation", "Insert as-is", "text.cursor"),
            ("appleTranslate", "Apple Translate", "globe"),
        ]
        for action in customActions {
            actions.append((action.id.uuidString, action.name, "bolt.fill"))
        }
        return actions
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
        }
    }

    private func quickActionRow(label: String, icon: String, mode: String, index: Int, isSelected: Bool) -> some View {
        let shortcutKeys = QuickActionPanelController.shortcutLabels
        let shortcut = index < shortcutKeys.count ? shortcutKeys[index] : nil

        return Button {
            onAction(mode)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 12))
                Spacer()
                if let shortcut {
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
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
        .onHover { hovering in
            if hovering {
                selection.selectedIndex = index
            }
        }
    }
}
