import SwiftUI

struct MemoryView: View {
    @EnvironmentObject private var memory: MemoryStore
    @EnvironmentObject private var projects: ProjectStore
    @Environment(\.dismiss) private var dismiss

    @State private var newText = ""
    @State private var global = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    Text("Ce que ALVéON retient d'une conversation à l'autre. Tout reste sur l'iPhone ; vous pouvez tout relire et tout supprimer.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Ajouter un souvenir")
                    TextField("Ex. : je préfère Swift et des réponses courtes", text: $newText, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                    HStack {
                        Toggle("Global", isOn: $global)
                            .toggleStyle(.switch)
                            .fixedSize()
                        Spacer()
                        Button("Enregistrer") {
                            memory.add(text: newText, project: global ? nil : projects.selected?.name)
                            newText = ""
                        }
                        .buttonStyle(PillButtonStyle(prominent: true))
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .foregroundStyle(Theme.textPrimary)
                }

                SectionLabel("Souvenirs (\(memory.items.count))")
                if memory.items.isEmpty {
                    Text("Rien pour l'instant. L'agent peut en ajouter via l'outil memory_save.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
                ForEach(memory.items) { item in
                    Card {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.text).font(.subheadline).foregroundStyle(Theme.textPrimary)
                                Text(item.project.map { "Projet : \($0)" } ?? "Global")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Button { memory.remove(id: item.id) } label: {
                                Image(systemName: "trash").foregroundStyle(Theme.textSecondary)
                            }
                            .accessibilityLabel("Supprimer ce souvenir")
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Mémoire")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } }
        }
    }
}
