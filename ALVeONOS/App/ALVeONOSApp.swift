import SwiftUI

@main
struct ALVeONOSApp: App {
    @StateObject private var app = AppModel()
    @StateObject private var models = ModelStore()
    @StateObject private var projects = ProjectStore()
    @StateObject private var memory = MemoryStore()
    @StateObject private var skills = SkillStore()
    @StateObject private var benchmark = BenchmarkRunner()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(models)
                .environmentObject(projects)
                .environmentObject(memory)
                .environmentObject(skills)
                .environmentObject(benchmark)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
