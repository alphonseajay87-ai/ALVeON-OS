import SwiftUI

enum WorkTab: String, CaseIterable, Hashable {
    case chat = "Chat"
    case files = "Fichiers"
}

enum AppSheet: String, Identifiable {
    case models, memory, skills, benchmark
    var id: String { rawValue }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var models: ModelStore
    @EnvironmentObject private var projects: ProjectStore
    @EnvironmentObject private var memory: MemoryStore
    @EnvironmentObject private var skills: SkillStore

    @State private var showSidebar = false
    @State private var tab: WorkTab = .chat
    @State private var sheet: AppSheet?

    var body: some View {
        ZStack(alignment: .leading) {
            Theme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                content
            }

            if showSidebar {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture { closeSidebar() }
                    .transition(.opacity)

                SidebarView(
                    onSelect: { closeSidebar() },
                    onOpen: { kind in
                        closeSidebar()
                        sheet = kind
                    })
                    .transition(.move(edge: .leading))
                    .gesture(DragGesture().onEnded { if $0.translation.width < -40 { closeSidebar() } })
            }
        }
        .sheet(item: $sheet) { kind in
            NavigationStack {
                switch kind {
                case .models: ModelsView()
                case .memory: MemoryView()
                case .skills: SkillsView()
                case .benchmark: BenchmarkView()
                }
            }
            .preferredColorScheme(.dark)
        }
        .task { await autoload() }
    }

    // MARK: En-tête

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showSidebar = true }
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.title3)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("Ouvrir les projets")

                VStack(alignment: .leading, spacing: 2) {
                    Text(projects.selected?.name ?? "ALVéON OS")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    statusPill
                }
                Spacer()
                ALVLogo(size: 30)
            }
            SegmentedPills(options: WorkTab.allCases, selection: $tab) { $0.rawValue }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var statusPill: some View {
        Button { sheet = .models } label: {
            HStack(spacing: 6) {
                Circle().fill(statusColor).frame(width: 6, height: 6)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private var statusText: String {
        switch app.loadState {
        case .idle: return models.models.isEmpty ? "Aucun modèle — importer" : "Modèle non chargé"
        case .loading(let n): return "Chargement de \(n)…"
        case .ready(let n): return "\(n) · hors-ligne"
        case .failed: return "Échec du chargement"
        }
    }

    private var statusColor: Color {
        switch app.loadState {
        case .ready: return Theme.success
        case .loading: return Theme.accent
        case .failed: return Theme.danger
        case .idle: return Theme.textTertiary
        }
    }

    // MARK: Contenu

    @ViewBuilder
    private var content: some View {
        if let project = projects.selected {
            let runner = app.runner(for: project, memory: memory, projects: projects, skills: skills)
            switch tab {
            case .chat:
                ChatView(runner: runner, openModels: { sheet = .models })
                    .id(project.id)
            case .files:
                FilesView(project: project, reloadKey: runner.conversation.messages.count)
                    .id(project.id)
            }
        } else {
            Spacer()
            Text("Créez un projet depuis le menu.")
                .foregroundStyle(Theme.textSecondary)
            Spacer()
        }
    }

    private func closeSidebar() {
        withAnimation(.easeInOut(duration: 0.25)) { showSidebar = false }
    }

    private func autoload() async {
        guard case .idle = app.loadState, let active = models.activeModel else { return }
        if app.previousLoadCrashed {
            // Le dernier chargement a fait fermer l'app : on ne reboucle pas, on laisse l'utilisateur choisir.
            return
        }
        await app.loadModel(active)
    }
}
