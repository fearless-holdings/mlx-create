import MCApp
import SwiftUI

@main
struct MLXCreateApp: App {
    @NSApplicationDelegateAdaptor(MLXCreateAppDelegate.self) private var appDelegate
    private let launch = LaunchState.start(edition: .community)

    var body: some Scene { MLXCreateScenes(launch: launch) }
}
