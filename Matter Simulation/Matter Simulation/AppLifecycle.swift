//
//  AppLifecycle.swift
//  Matter Simulation
//
//  Created by Phineas Guo on 2026/10/29.
//
import AppKit

@MainActor
final class AppLifecycle: NSObject, NSApplicationDelegate {
    var store: SimulationStore?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let store else { return .terminateNow }
        Task {
            await store.stopAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
