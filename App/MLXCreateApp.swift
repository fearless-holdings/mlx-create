import MCApp
import SwiftUI

@main
struct MLXCreateApp: App {
    @NSApplicationDelegateAdaptor(MLXCreateAppDelegate.self) private var appDelegate

    var body: some Scene { MLXCreateScenes(edition: .community) }
}
