import AppKit
import SwiftUI

/// Security board: a read-only checklist of macOS's built-in protections. Furl never changes a
/// setting; rows that need a look open the right System Settings pane.
struct SecurityView: View {
    @ObservedObject var store: SecurityStore

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(title: "Security",
                         subtitle: "macOS’s built-in protections. Furl only reads these; you change them in System Settings.") {
                Button("Check Again") { Task { await store.refresh() } }
                    .buttonStyle(ToolbarButtonStyle())
                    .disabled(store.isChecking)
            }

            if store.checks.isEmpty {
                ScanningPlaceholder(message: "Checking macOS’s protections…", hint: "This takes a few seconds.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        summary
                        ForEach(SecurityCheckID.Group.allCases, id: \.self) { group in
                            let rows = store.checks.filter { $0.id.group == group }
                            if !rows.isEmpty { card(group, rows) }
                        }
                    }
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.vertical, 16)
                }
            }
        }
        .background(Theme.ground)
        .task { await store.refresh() }
    }

    // MARK: - Summary

    private var summary: some View {
        let attention = store.attentionCount
        let unknown = store.unknownCount
        let title: String
        let detail: String
        if attention == 0 && unknown == 0 {
            title = "Everything is on."
            detail = "macOS’s built-in protections are all doing their job."
        } else if attention == 0 {
            title = "Nothing to look at."
            detail = unknown == 1 ? "Furl can’t check one setting." : "Furl can’t check \(unknown) settings."
        } else {
            title = attention == 1 ? "1 thing to look at." : "\(attention) things to look at."
            var line = attention == 1 ? "Change it in System Settings." : "Change them in System Settings."
            if unknown > 0 { line += unknown == 1 ? " Furl can’t check one setting." : " Furl can’t check \(unknown) settings." }
            detail = line
        }
        return HStack(spacing: 12) {
            Image(systemName: attention == 0 ? "checkmark.shield" : "exclamationmark.triangle")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(attention == 0 ? Theme.safe : Theme.warning)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.caption).foregroundStyle(Theme.inkSecondary)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Cards

    private func card(_ group: SecurityCheckID.Group, _ rows: [SecurityCheck]) -> some View {
        VStack(spacing: 0) {
            SectionLabel(text: group.rawValue)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surfaceSubtle)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, check in
                SecurityRow(check: check)
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) }
                    }
            }
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
    }
}

private struct SecurityRow: View {
    let check: SecurityCheck

    private enum Look { case safe, attention, quiet }

    private var look: Look {
        if check.needsAttention { return .attention }
        if check.isSafe { return .safe }
        return .quiet
    }

    private var icon: String {
        switch check.state {
        case .unknown: return "questionmark.circle"
        case .info: return "info.circle"
        case .on, .off: return check.needsAttention ? "exclamationmark.triangle" : "checkmark.shield"
        }
    }

    private var fg: Color {
        switch look {
        case .safe: return Theme.safe
        case .attention: return Theme.warning
        case .quiet: return Theme.inkSecondary
        }
    }

    private var tint: Color {
        switch look {
        case .safe: return Theme.safeTint
        case .attention: return Theme.warningTint
        case .quiet: return Theme.hairline
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(fg)
                .frame(width: 30, height: 30)
                .background(tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.id.title).font(Theme.bodyStrong).foregroundStyle(Theme.ink)
                Text(check.id.sentence)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if let detail = check.detail {
                    Text(detail).font(Theme.caption).foregroundStyle(Theme.inkSecondary).lineLimit(1)
                }
                if let url = check.id.settingsURL {
                    if check.needsAttention {
                        Button("Open Settings") { NSWorkspace.shared.open(url) }
                            .buttonStyle(SweepButtonStyle(kind: .secondary, height: 26))
                    } else if check.state == .unknown {
                        Button("Check in Settings") { NSWorkspace.shared.open(url) }
                            .buttonStyle(SweepLinkStyle())
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                Text(check.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(fg)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(tint, in: Capsule())
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
