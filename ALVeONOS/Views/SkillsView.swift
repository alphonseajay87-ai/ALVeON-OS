import SwiftUI
import UniformTypeIdentifiers

struct SkillsView: View {
    @EnvironmentObject private var skills: SkillStore
    @Environment(\.dismiss) private var dismiss

    @State private var importing = false
    @State private var url = ""
    @State private var toDelete: Skill?
    @State private var preview: Skill?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    Text("Un skill est un mode d'emploi (fichier SKILL.md) que l'agent lit avant une tâche. Il ne s'en sert que s'il est activé. Tapez /nom-du-skill dans le chat pour en imposer un. Les scripts contenus dans un skill ne sont jamais exécutés.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                SectionLabel("Mes skills (\(skills.skills.count))")
                if skills.skills.isEmpty {
                    Text("Aucun skill.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                ForEach(skills.skills) { skill in
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(skill.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                                    Text(skill.description).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { skill.enabled },
                                    set: { skills.setEnabled(skill, $0) }))
                                    .labelsHidden()
                            }
                            HStack(spacing: 16) {
                                Button("Lire") { preview = skill }
                                Button("Supprimer", role: .destructive) { toDelete = skill }
                            }
                            .font(.caption.weight(.medium))
                        }
                    }
                }

                SectionLabel("Ajouter")
                Button { importing = true } label: {
                    Label("Importer depuis Fichiers", systemImage: "folder")
                }
                .buttonStyle(PillButtonStyle())

                VStack(alignment: .leading, spacing: 8) {
                    Text("Télécharger depuis GitHub (seule action qui utilise internet, uniquement quand vous appuyez).")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    TextField("https://github.com/utilisateur/depot/tree/main/skills/nom", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                    HStack {
                        Button("Télécharger") {
                            let input = url
                            Task { await skills.installFromGitHub(input); if skills.message?.contains("téléchargé") == true { url = "" } }
                        }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || skills.isWorking)
                        if skills.isWorking { ProgressView() }
                    }
                }

                if let message = skills.message {
                    Text(message).font(.footnote).foregroundStyle(Theme.accent)
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder, .plainText, .data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): skills.importItems(urls)
            case .failure(let error): skills.message = error.localizedDescription
            }
        }
        .sheet(item: $preview) { skill in
            NavigationStack {
                ScrollView {
                    Text(skills.mainText(skill))
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .textSelection(.enabled)
                }
                .background(Theme.background)
                .navigationTitle(skill.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { preview = nil } } }
            }
            .preferredColorScheme(.dark)
        }
        .confirmationDialog(
            "Supprimer « \(toDelete?.name ?? "") » ?",
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Supprimer", role: .destructive) {
                if let s = toDelete { skills.delete(s) }
                toDelete = nil
            }
        }
    }
}
