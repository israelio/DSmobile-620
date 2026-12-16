import ScanCore
import SwiftUI

/// First-run walkthrough: installs the scanner driver and guides the user through the System Settings approval.
/// Installing is automatic; macOS only lets the user themselves approve a system extension, so that step is guided.
struct SetupGuide: View {
    static let seenKey = "setupGuideSeen"
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.installing

    private enum Phase: Equatable { case installing, installed, failed(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set up your DS-620").font(.system(size: 18, weight: .bold))
            Text("The scanner needs a small driver. macOS asks you to approve it once.")
                .font(.system(size: 13)).foregroundStyle(Theme.muted)
            step(1, "Installing the driver", state: phase == .installing ? .active : .done)
            step(2, "Approve it in System Settings", state: approvalState) {
                Text("Open **Login Items & Extensions**, scroll to **Driver Extensions**, switch on **Brother DS-620 Scanner Driver** and enter your password.")
                Button("Open System Settings") { NSWorkspace.shared.open(Self.settingsURL) }.buttonStyle(GlassButton())
            }
            step(3, "Unplug the scanner and plug it back in", state: model.deviceOnline ? .done : phase == .installed ? .active : .waiting)
            if case .failed(let msg) = phase {
                Text(msg).font(.system(size: 12)).foregroundStyle(Theme.danger).textSelection(.enabled)
                Button("Try again") { Task { await install() } }.buttonStyle(GlassButton())
            }
            HStack {
                Spacer()
                Button(model.deviceOnline ? "Done" : "Close") { dismiss() }.buttonStyle(GlassButton())
            }
        }
        .padding(24).frame(width: 460)
        .background(Backdrop()).foregroundStyle(Theme.fg).preferredColorScheme(.dark)
        .task { await install() }
        .onChange(of: model.deviceOnline) { _, online in if online { dismiss() } }
    }

    private var approvalState: StepState {
        switch phase {
        case .installing: .active
        case .installed: .done
        case .failed: .waiting
        }
    }

    private func install() async {
        phase = .installing
        await model.installDriver()
        phase = model.error == nil ? .installed : .failed(model.error ?? "")
    }

    private enum StepState { case waiting, active, done }

    private func step(_ n: Int, _ title: String, state: StepState) -> some View { step(n, title, state: state) { EmptyView() } }

    private func step<Detail: View>(_ n: Int, _ title: String, state: StepState, @ViewBuilder detail: () -> Detail) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(state == .done ? Theme.ok : Color.white.opacity(state == .active ? 0.25 : 0.1)).frame(width: 26, height: 26)
                if state == .done { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.black) }
                else { Text("\(n)").font(.system(size: 12, weight: .semibold)) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 14, weight: .semibold)).opacity(state == .waiting ? 0.5 : 1)
                if state == .active { detail().font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
        }
    }
}
