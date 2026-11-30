import SwiftUI
import UniformTypeIdentifiers

struct ModelsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var models: ModelStore
    @Environment(\.dismiss) private var dismiss

    @State private var importing = false
    @State private var toDelete: ModelRecord?

    private let contextOptions = [2048, 3072, 4096, 6144]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if app.previousLoadCrashed {
                    banner("Le dernier chargement a été interrompu par iOS (mémoire insuffisante). Choisissez un contexte de 2048 ou un modèle plus léger.", color: Theme.danger)
                }

                SectionLabel("Modèles sur cet iPhone")

                if models.models.isEmpty {
                    Card {
                        Text("Aucun modèle. Importez un fichier .gguf depuis l'app Fichiers : il est copié dans le stockage de l'app et reste 100 % local.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    ForEach(models.models) { model in modelCard(model) }
                }

                if let progress = models.importProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress).tint(Theme.accent)
                        Text("Import en cours… \(Int(progress * 100)) %")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                if let message = models.message {
                    banner(message, color: Theme.accent)
                }

                Button { importing = true } label: {
                    Label("Importer un modèle GGUF", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(models.importProgress != nil)

                runtimeSettings

                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("À comparer dans Benchmark")
                        Text("Qwen2.5-Coder 1.5B, Qwen2.5-Coder 3B et Qwen3 4B en quantification Q4_K_M. Importez-les, lancez le benchmark, puis choisissez celui que votre iPhone 13 mini fait tourner de façon stable.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Modèles")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                Task { await models.importModel(from: url) }
            case .failure(let error):
                models.message = error.localizedDescription
            }
        }
        .confirmationDialog(
            "Supprimer « \(toDelete?.displayName ?? "") » ?",
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Supprimer le modèle", role: .destructive) {
                if let m = toDelete {
                    Task {
                        if models.activeFileName == m.fileName { await app.unloadModel() }
                        models.delete(m)
                    }
                }
                toDelete = nil
            }
            Button("Annuler", role: .cancel) { toDelete = nil }
        }
    }

    // MARK: Carte modèle

    private func modelCard(_ model: ModelRecord) -> some View {
        let isActive = models.activeFileName == model.fileName
        let isLoaded: Bool = { if case .ready(let n) = app.loadState { return n == model.displayName } else { return false } }()

        return Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.displayName)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(2)
                        Text([model.sizeText, model.architecture, model.contextTrain.map { "ctx \($0)" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Menu {
                        Button(role: .destructive) { toDelete = model } label: { Label("Supprimer", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").foregroundStyle(Theme.textSecondary).frame(width: 30, height: 30)
                    }
                }

                switch app.loadState {
                case .loading(let name) where name == model.displayName:
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.accent)
                        Text("Chargement…").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                default:
                    HStack(spacing: 10) {
                        if isLoaded {
                            Label("Chargé", systemImage: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Theme.success)
                            Spacer()
                            Button("Décharger") { Task { await app.unloadModel() } }
                                .buttonStyle(PillButtonStyle())
                        } else {
                            Button(isActive ? "Charger" : "Utiliser ce modèle") {
                                models.activeFileName = model.fileName
                                Task { await app.loadModel(model) }
                            }
                            .buttonStyle(PillButtonStyle(prominent: true))
                        }
                    }
                }

                if case .failed(let why) = app.loadState, isActive {
                    Text(why).font(.footnote).foregroundStyle(Theme.danger)
                }
            }
        }
    }

    // MARK: Réglages du runtime

    private var runtimeSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Réglages du runtime")
            Card {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Taille du contexte").font(.subheadline).foregroundStyle(Theme.textPrimary)
                        SegmentedPills(options: contextOptions, selection: $app.config.contextSize) { "\($0)" }
                        Text("Plus grand = plus de mémoire. Sur 4 Go de RAM, 2048 à 4096 est raisonnable.")
                            .font(.caption).foregroundStyle(Theme.textTertiary)
                    }

                    Toggle("Accélération GPU (Metal)", isOn: Binding(
                        get: { app.config.gpuLayers > 0 },
                        set: { app.config.gpuLayers = $0 ? 99 : 0 }))
                    Stepper("Threads CPU : \(app.config.threads)", value: $app.config.threads, in: 2...6)
                    Toggle("Couper le raisonnement long (Qwen3)", isOn: $app.config.disableThinking)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "Température : %.2f", app.temperature)).font(.subheadline)
                        Slider(value: $app.temperature, in: 0...1, step: 0.05)
                    }
                    Stepper("Réponse max : \(app.maxTokens) tokens", value: $app.maxTokens, in: 256...2048, step: 256)

                    Text("Contexte, GPU et threads s'appliquent au prochain chargement du modèle.")
                        .font(.caption).foregroundStyle(Theme.textTertiary)
                }
                .foregroundStyle(Theme.textPrimary)
            }
        }
    }

    private func banner(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.1)))
    }
}
