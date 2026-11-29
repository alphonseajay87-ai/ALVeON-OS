import SwiftUI

struct FilesView: View {
    let project: Project
    /// Change quand l'agent a agi : relit le dossier.
    let reloadKey: Int

    private struct OpenFile: Identifiable {
        let id = UUID()
        let name: String
        let text: String
    }

    private enum CreateKind: String { case file = "Nouveau fichier", folder = "Nouveau dossier" }

    @State private var path: [String] = []
    @State private var entries: [SandboxEntry] = []
    @State private var errorText: String?
    @State private var openFile: OpenFile?
    @State private var creating: CreateKind?
    @State private var newName = ""
    @State private var toDelete: SandboxEntry?

    private var relativePath: String { path.isEmpty ? "." : path.joined(separator: "/") }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            Divider().overlay(Theme.stroke)

            if entries.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.largeTitle)
                        .foregroundStyle(Theme.textTertiary)
                    Text("Dossier vide")
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in row(entry) }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }

            if let errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(Theme.danger)
                    .padding(10)
            }
        }
        .onAppear(perform: reload)
        .onChange(of: reloadKey) { _ in reload() }
        .onChange(of: path) { _ in reload() }
        .sheet(item: $openFile) { file in
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    Text(file.text)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .textSelection(.enabled)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.background)
                .navigationTitle(file.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fermer") { openFile = nil }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
        .alert(creating?.rawValue ?? "", isPresented: Binding(get: { creating != nil }, set: { if !$0 { creating = nil } })) {
            TextField("Nom", text: $newName)
            Button("Créer") { create() }
            Button("Annuler", role: .cancel) { creating = nil }
        }
        .confirmationDialog(
            "Supprimer « \(toDelete?.name ?? "") » ?",
            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Supprimer", role: .destructive) { delete() }
            Button("Annuler", role: .cancel) { toDelete = nil }
        }
    }

    // MARK: Éléments

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            if !path.isEmpty {
                Button { path.removeLast() } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 32)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    crumb(project.name, index: 0)
                    ForEach(Array(path.enumerated()), id: \.offset) { i, name in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.textTertiary)
                        crumb(name, index: i + 1)
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button { newName = ""; creating = .file } label: { Label("Nouveau fichier", systemImage: "doc.badge.plus") }
                Button { newName = ""; creating = .folder } label: { Label("Nouveau dossier", systemImage: "folder.badge.plus") }
            } label: {
                Image(systemName: "plus")
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32, height: 32)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func crumb(_ title: String, index: Int) -> some View {
        Button { path = Array(path.prefix(index == 0 ? 0 : index)) } label: {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(index == path.count ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
    }

    private func row(_ entry: SandboxEntry) -> some View {
        Button {
            if entry.isDirectory {
                path.append(entry.name)
            } else {
                open(entry)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.isDirectory ? "folder.fill" : icon(for: entry.name))
                    .frame(width: 24)
                    .foregroundStyle(entry.isDirectory ? Theme.accent : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if !entry.isDirectory {
                        Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer()
                if entry.isDirectory {
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { toDelete = entry } label: { Label("Supprimer", systemImage: "trash") }
        }
    }

    private func icon(for name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "swift", "py", "js", "ts", "c", "cpp", "h", "java", "kt", "rs", "go", "html", "css", "json", "yml", "yaml", "sh":
            return "chevron.left.forwardslash.chevron.right"
        case "md", "txt": return "doc.text"
        default: return "doc"
        }
    }

    // MARK: Actions

    private func reload() {
        do {
            entries = try project.sandbox.list(relativePath)
            errorText = nil
        } catch {
            // Le dossier n'existe peut-être plus (supprimé par l'agent) : on remonte à la racine.
            if !path.isEmpty { path = [] } else { entries = []; errorText = error.localizedDescription }
        }
    }

    private func child(_ name: String) -> String {
        path.isEmpty ? name : relativePath + "/" + name
    }

    private func open(_ entry: SandboxEntry) {
        do {
            let text = try project.sandbox.readText(child(entry.name))
            openFile = OpenFile(name: entry.name, text: text)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func create() {
        let name = ProjectStore.sanitize(newName)
        defer { creating = nil }
        guard !name.isEmpty, let kind = creating else { return }
        do {
            switch kind {
            case .file: try project.sandbox.write(child(name), content: "")
            case .folder: try project.sandbox.makeDirectory(child(name))
            }
            reload()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func delete() {
        guard let entry = toDelete else { return }
        do {
            try project.sandbox.delete(child(entry.name))
            reload()
        } catch {
            errorText = error.localizedDescription
        }
        toDelete = nil
    }
}
