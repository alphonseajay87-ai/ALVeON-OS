import SwiftUI

struct SidebarView: View {
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var app: AppModel

    let onSelect: () -> Void
    let onOpen: (AppSheet) -> Void

    @State private var showNew = false
    @State private var newName = ""
    @State private var toDelete: Project?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ALVLogo(size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ALVéON OS")
                        .font(.system(.title3, design: .serif))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Agent hors-ligne")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.top, 24)
            .padding(.bottom, 22)

            HStack {
                SectionLabel("Projets")
                Spacer()
                Button { newName = ""; showNew = true } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("Nouveau projet")
            }
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(projects.projects) { project in
                        projectRow(project)
                    }
                }
            }

            Divider().overlay(Theme.stroke).padding(.vertical, 10)

            menuRow("Modèles", icon: "cpu", sheet: .models)
            menuRow("Mémoire", icon: "brain", sheet: .memory)
            menuRow("Skills", icon: "sparkles", sheet: .skills)
            menuRow("Benchmark", icon: "gauge.with.dots.needle.50percent", sheet: .benchmark)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.surface.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.stroke).frame(width: 1).ignoresSafeArea()
        }
        .alert("Nouveau projet", isPresented: $showNew) {
            TextField("Nom du projet", text: $newName)
            Button("Créer") {
                projects.create(name: newName)
                onSelect()
            }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog(
            "Supprimer « \(toDelete?.name ?? "") » ?",
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Supprimer le projet et ses fichiers", role: .destructive) {
                if let p = toDelete {
                    app.forgetRunner(for: p)
                    projects.delete(p)
                }
                toDelete = nil
            }
            Button("Annuler", role: .cancel) { toDelete = nil }
        } message: {
            Text("Les fichiers du projet et sa conversation seront effacés définitivement.")
        }
    }

    private func projectRow(_ project: Project) -> some View {
        let selected = projects.selected == project
        return Button {
            projects.selected = project
            onSelect()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "folder.fill" : "folder")
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                Text(project.name)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Theme.accentSoft : Color.clear))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { toDelete = project } label: {
                Label("Supprimer", systemImage: "trash")
            }
        }
    }

    private func menuRow(_ title: String, icon: String, sheet: AppSheet) -> some View {
        Button { onOpen(sheet) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                    .foregroundStyle(Theme.textSecondary)
                Text(title).foregroundStyle(Theme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
    }
}
