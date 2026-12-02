import SwiftUI

struct MessageRow: View {
    let message: ChatMessage

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.content)
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surfaceHigh))
                    .textSelection(.enabled)
            }
        case .assistant:
            let visible = ToolCallParser.parse(message.content).visibleText
            if !visible.isEmpty {
                RichText(text: visible)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .tool:
            ToolCard(message: message)
        case .system:
            EmptyView()
        }
    }
}

struct ToolCard: View {
    let message: ChatMessage
    @State private var expanded = false

    var body: some View {
        Button { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: message.isError ? "exclamationmark.triangle" : "wrench.and.screwdriver")
                        .font(.caption)
                        .foregroundStyle(message.isError ? Theme.danger : Theme.accent)
                    Text(message.toolName ?? "outil")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(message.content)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(message.isError ? Theme.danger : Theme.textSecondary)
                    .lineLimit(expanded ? nil : 3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct PlanCard: View {
    let steps: [PlanStep]
    @State private var collapsed = false

    private var doneCount: Int { steps.filter { $0.status == .done }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation { collapsed.toggle() } } label: {
                HStack {
                    SectionLabel("Plan")
                    Spacer()
                    Text("\(doneCount)/\(steps.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                    Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .buttonStyle(.plain)

            if !collapsed {
                ForEach(steps) { step in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(step.status))
                            .font(.subheadline)
                            .foregroundStyle(color(step.status))
                        Text(step.title)
                            .font(.subheadline)
                            .foregroundStyle(step.status == .done ? Theme.textTertiary : Theme.textPrimary)
                            .strikethrough(step.status == .done)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.accentSoft))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(Theme.accent.opacity(0.25), lineWidth: 1))
    }

    private func icon(_ s: PlanStep.Status) -> String {
        switch s {
        case .pending: return "circle"
        case .in_progress: return "circle.dotted"
        case .done: return "checkmark.circle.fill"
        }
    }

    private func color(_ s: PlanStep.Status) -> Color {
        switch s {
        case .pending: return Theme.textTertiary
        case .in_progress: return Theme.accent
        case .done: return Theme.success
        }
    }
}

/// Demande d'accord avant toute modification ou suppression.
struct ApprovalCard: View {
    let request: ApprovalRequest
    let onDecision: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Theme.accent)
                Text(request.title)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
            }
            if !request.detail.isEmpty {
                ScrollView {
                    Text(request.detail)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35)))
            }
            HStack(spacing: 10) {
                Button("Refuser") { onDecision(false) }
                    .buttonStyle(PillButtonStyle())
                    .frame(maxWidth: .infinity)
                Button("Autoriser") { onDecision(true) }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.surfaceHigh))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).stroke(Theme.accent.opacity(0.4), lineWidth: 1))
    }
}
