import SwiftUI
import UIKit

struct BenchmarkView: View {
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var bench: BenchmarkRunner
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selected: Set<String> = []
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Card {
                    Text("Mesure sur cet iPhone le chargement, la vitesse et la mémoire de chaque modèle, avec des contextes de 2048 et 4096. Gardez l'app ouverte pendant le test : l'écran reste allumé.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                SectionLabel("Modèles à tester")
                if models.models.isEmpty {
                    Text("Importez d'abord des modèles dans l'onglet Modèles.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(models.models) { model in
                        Button { toggle(model) } label: {
                            HStack {
                                Image(systemName: selected.contains(model.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(model.id) ? Theme.accent : Theme.textTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.displayName).foregroundStyle(Theme.textPrimary).lineLimit(1)
                                    Text(model.sizeText).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if bench.isRunning {
                    HStack(spacing: 10) {
                        ProgressView().tint(Theme.accent)
                        Text(bench.status ?? "…").font(.subheadline).foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("Annuler") { bench.cancel() }.buttonStyle(PillButtonStyle())
                    }
                } else {
                    Button { start() } label: {
                        Label("Lancer le benchmark", systemImage: "play.fill")
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(selected.isEmpty)
                }

                if !bench.results.isEmpty {
                    HStack {
                        SectionLabel("Résultats")
                        Spacer()
                        Button(copied ? "Copié" : "Copier le résumé") { copySummary() }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.accent)
                        Button("Effacer") { bench.clear() }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let best = bestResult {
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                SectionLabel("Meilleur compromis (indicatif)")
                                Text("\(best.modelName) · contexte \(best.contextSize)")
                                    .font(.headline).foregroundStyle(Theme.accent)
                                Text(String(format: "%.1f tok/s, %.0f Mo de marge avant fermeture par iOS", best.generationTPS, best.availableMB))
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    ForEach(bench.results) { resultCard($0) }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Benchmark")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
        }
        .onAppear { if selected.isEmpty { selected = Set(models.models.map(\.id)) } }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: Résultats

    private func resultCard(_ r: BenchmarkResult) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(r.modelName).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Spacer()
                    Text("ctx \(r.contextSize)").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if r.success {
                    metricRow("Chargement", String(format: "%.1f s", r.loadSeconds))
                    metricRow("Prompt", String(format: "%.0f tok/s (%d tokens)", r.promptTPS, r.promptTokens))
                    metricRow("Génération", String(format: "%.1f tok/s", r.generationTPS))
                    metricRow("Mémoire utilisée", String(format: "%.0f Mo", r.footprintMB))
                    metricRow("Marge avant fermeture", String(format: "%.0f Mo", r.availableMB))
                    metricRow("Température appareil", r.thermal)
                } else {
                    Text(r.error ?? "Échec").font(.footnote).foregroundStyle(Theme.danger)
                }
            }
        }
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value).font(.caption.monospacedDigit()).foregroundStyle(Theme.textPrimary)
        }
    }

    /// Plus rapide parmi les tests réussis qui gardent au moins 400 Mo de marge mémoire.
    private var bestResult: BenchmarkResult? {
        bench.results
            .filter { $0.success && $0.availableMB >= 400 && $0.generationTPS > 0 }
            .max { $0.generationTPS < $1.generationTPS }
    }

    // MARK: Actions

    private func toggle(_ model: ModelRecord) {
        if selected.contains(model.id) { selected.remove(model.id) } else { selected.insert(model.id) }
    }

    private func start() {
        let chosen = models.models.filter { selected.contains($0.id) }
        guard !chosen.isEmpty else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            // Libère le modèle actif : un seul modèle en mémoire à la fois pour des mesures fiables.
            await app.unloadModel()
            bench.run(models: chosen)
        }
    }

    private func copySummary() {
        let lines = bench.results.map { r -> String in
            r.success
                ? String(format: "%@ | ctx %d | load %.1fs | prompt %.0f t/s | gen %.1f t/s | RAM %.0f Mo | marge %.0f Mo | %@",
                         r.modelName, r.contextSize, r.loadSeconds, r.promptTPS, r.generationTPS, r.footprintMB, r.availableMB, r.thermal)
                : "\(r.modelName) | ctx \(r.contextSize) | ÉCHEC : \(r.error ?? "?")"
        }
        UIPasteboard.general.string = "ALVéON OS — benchmark\n" + lines.joined(separator: "\n")
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }
}
