//
//  Matter_SimulationApp.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/27.
//

import SwiftUI
import SwiftData

@main
struct Matter_SimulationApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @State private var store = SimulationStore()

    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            MatterDevice.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
                .onAppear { lifecycle.store = store }
        }
        .modelContainer(sharedModelContainer)
    }
}
