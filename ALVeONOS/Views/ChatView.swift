import SwiftUI

struct ChatView: View {
    @ObservedObject var runner: AgentRunner
    @EnvironmentObject private var app: AppModel
    let openModels: () -> Void

    @State private var input = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if !runner.conversation.plan.isEmpty {
                            PlanCard(steps: runner.conversation.plan)
                        }

                        if runner.conversation.messages.isEmpty && !runner.isRunning {
                            emptyState
                        }

                        ForEach(runner.conversation.messages) { message in
                            MessageRow(message: message)
                                .id(message.id)
                        }

                        if runner.isRunning {
                            streamingRow
                        }

                        if let error = runner.errorText {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(Theme.danger)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.danger.opacity(0.1)))
                        }

                        statsLine

                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: runner.conversation.messages.count) { _ in scrollToBottom(proxy) }
                .onChange(of: runner.streamingText) { _ in scrollToBottom(proxy, animated: false) }
                .onAppear { scrollToBottom(proxy, animated: false) }
            }

            if let request = runner.pendingApproval {
                ApprovalCard(request: request) { runner.resolveApproval($0) }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                composer
            }
        }
        .animation(.easeInOut(duration: 0.2), value: runner.pendingApproval?.id)
    }

    // MARK: Éléments

    private var streamingRow: some View {
        let visible = ToolCallParser.parse(runner.streamingText).visibleText
        return VStack(alignment: .leading, spacing: 8) {
            if visible.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text(runner.streamingText.contains("<tool_call>") ? "Prépare une action…" : "Réfléchit…")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            } else {
                RichText(text: visible)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statsLine: some View {
        Group {
            if let s = runner.lastStats, !runner.isRunning, s.generatedTokens > 0 {
                Text(String(format: "%.1f tok/s · %d tokens", s.generationTokensPerSecond, s.generatedTokens))
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ALVLogo(size: 64).padding(.top, 36)
            Text("Que voulez-vous construire ?")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.textPrimary)

            if !app.isReady {
                Button("Importer ou charger un modèle", action: openModels)
                    .buttonStyle(PillButtonStyle(prominent: true))
            }

            VStack(spacing: 8) {
                suggestion("Liste les fichiers du projet")
                suggestion("Crée un fichier README.md pour ce projet")
                suggestion("Explique-moi ce que tu peux faire hors-ligne")
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func suggestion(_ text: String) -> some View {
        Button { input = text; focused = true } label: {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Écrivez à ALVéON…", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

            Button(action: primaryAction) {
                Image(systemName: runner.isRunning ? "stop.fill" : "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.black)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(canSend || runner.isRunning ? Theme.accent : Theme.accent.opacity(0.3)))
            }
            .disabled(!canSend && !runner.isRunning)
            .accessibilityLabel(runner.isRunning ? "Arrêter" : "Envoyer")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Theme.background)
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func primaryAction() {
        if runner.isRunning {
            runner.stop()
        } else {
            let text = input
            input = ""
            runner.send(text)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
        } else {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }
}
