import AppKit
import MCEngine
import Observation
import SwiftUI

/// The app target's whole scene graph (D68). An edition target is a thin wrapper around this type.
public struct MLXCreateScenes: Scene {
    private let launch: LaunchState

    public init(launch: LaunchState) {
        self.launch = launch
    }

    public var body: some Scene {
        Window("MLX Create", id: "main") {
            switch launch.phase {
            case .loading:
                LaunchLoadingView()
            case .ready(let model):
                MainWindow(model: model)
            case .failed(let error):
                LaunchFailureView(error: error)
            }
        }
        .commands { MainCommands() }
        Settings {
            switch launch.phase {
            case .ready(let model):
                SettingsView(model: model)
            case .loading:
                ProgressView()
                    .padding(32)
                    .frame(width: 360, height: 160)
            case .failed(let error):
                SettingsFailureView(error: error)
            }
        }
    }
}

/// Where the launch stands. The library opens off the main actor, so the window shows a loading view until the model is ready (R15).
@MainActor
@Observable
public final class LaunchState {
    public enum Phase {
        case loading
        case ready(AppModel)
        case failed(Error)
    }

    private let edition: Edition
    public private(set) var phase: Phase = .loading

    public init(edition: Edition) {
        self.edition = edition
    }

    /// The app target's one launch owner. The lock and the open must not live in a Scene initializer, which SwiftUI
    /// may evaluate again: a repeated flock from this process would look like another instance and quit the app.
    public static func start(edition: Edition) -> LaunchState {
        enforceSingleInstance()
        let state = LaunchState(edition: edition)
        Task { await state.open() }
        return state
    }

    /// D28: the first instance holds `Engine/app.lock` for its whole life. A second instance brings the running app
    /// forward and quits before it opens the library or touches the engine.
    private static func enforceSingleInstance() {
        do {
            let support = try EnginePaths.defaultAppSupport()
            try InstanceLock.acquire(at: EnginePaths.appLockURL(appSupport: support))
        } catch InstanceLock.Failure.heldByAnotherInstance {
            let me = ProcessInfo.processInfo.processIdentifier
            NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .first { $0.processIdentifier != me }?
                .activate()
            exit(0)
        } catch {
            NSLog("mlx-create: single-instance lock unavailable: %@", error.localizedDescription)
        }
    }

    public func open() async {
        do {
            let model = try await AppModel.live(edition: edition)
            MLXCreateAppDelegate.model = model
            phase = .ready(model)
        } catch {
            phase = .failed(error)
        }
    }
}

/// Stops the engine before the app quits (LLD §5.8). AppKit asks the delegate, not the App struct, so the scene
/// hands over the model it created.
@MainActor
public final class MLXCreateAppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?

    public override init() {}

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        Task {
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// One window (D28, D33): closing it quits, and the queue resumes on the next launch (D29).
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Shown while the library opens. The open runs off the main actor, so this is all the window has to show (R15).
private struct LaunchLoadingView: View {
    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Opening library…")
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(minWidth: 480, minHeight: 200)
    }
}

/// Settings cannot assemble the app either when startup failed, so it explains the failure instead of spinning.
private struct SettingsFailureView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 12) {
            Text("Settings are unavailable")
                .font(.title2)
            Text("MLX Create could not start: \(error.localizedDescription)")
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .multilineTextAlignment(.center)
            Text("Quit and reopen MLX Create. If it fails again, the reason above says what to fix.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(width: 420, height: 190)
    }
}

/// Shown instead of the window when the app cannot be assembled (for example, the library cannot be opened).
private struct LaunchFailureView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 12) {
            Text("MLX Create could not start")
                .font(.title2)
            Text(error.localizedDescription)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(minWidth: 480, minHeight: 200)
    }
}
