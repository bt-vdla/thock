import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Lets the user mute key and mouse sounds in chosen apps, or play them only there (#66).
struct AppFilterSettingsView: View {
    @State private var mode = SettingsEngine.shared.getAppFilterMode()
    @State private var chosenBundleIDs = SettingsEngine.shared.getAppFilterBundleIDs()
    @State private var runningApps: [AppFilterService.RunningApp] = []
    @State private var refreshID = UUID()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                SettingsSectionView(title: L10n.appFilterSection) {
                    SettingsRowView(
                        title: L10n.appFilterPlaySounds,
                        subtitle: L10n.appFilterPlaySoundsSubtitle,
                        control: AnyView(
                            Picker(L10n.appFilterPlaySounds, selection: $mode) {
                                Text(L10n.appFilterEverywhere).tag(AppFilterMode.off)
                                Text(L10n.appFilterExceptChosen).tag(AppFilterMode.exceptChosen)
                                Text(L10n.appFilterOnlyChosen).tag(AppFilterMode.onlyChosen)
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                            .frame(width: 230)
                            .onChange(of: mode) { newMode in
                                SettingsEngine.shared.setAppFilterMode(newMode)
                            }
                        ),
                        isLast: true
                    )
                }

                if mode != .off {
                    SettingsSectionView(title: L10n.appFilterChosenApps, trailing: { addControls }) {
                        if chosenBundleIDs.isEmpty {
                            SettingsRowView(
                                title: L10n.appFilterEmpty,
                                subtitle: nil,
                                control: AnyView(EmptyView()),
                                isLast: true
                            )
                        } else {
                            ForEach(Array(chosenBundleIDs.enumerated()), id: \.element) { index, bundleID in
                                ChosenAppRowView(bundleID: bundleID, isLast: index == chosenBundleIDs.count - 1)
                            }
                        }
                    }
                }

                Spacer()
            }
            .padding([.leading, .trailing, .bottom], 20)
        }
        .id(refreshID)
        .ignoresSafeArea(edges: .top)
        .onAppear(perform: refreshRunningApps)
        .onReceive(NotificationCenter.default.publisher(for: .appFilterDidChange)) { _ in
            mode = SettingsEngine.shared.getAppFilterMode()
            chosenBundleIDs = SettingsEngine.shared.getAppFilterBundleIDs()
            refreshRunningApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshRunningApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshRunningApps()
        }
        .onReceive(NotificationCenter.default.publisher(for: .languageDidChange)) { _ in
            refreshID = UUID()
        }
    }

    private var addControls: some View {
        HStack(spacing: 6) {
            Spacer()

            Menu(L10n.appFilterAddRunning) {
                if runningApps.isEmpty {
                    Text(L10n.appFilterNoRunningApps)
                } else {
                    ForEach(runningApps) { app in
                        Button {
                            SettingsEngine.shared.addAppFilterBundleID(app.bundleID)
                        } label: {
                            Label {
                                Text(app.name)
                            } icon: {
                                Image(nsImage: app.icon)
                            }
                        }
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button(L10n.appFilterChooseFile) {
                presentAppPicker()
            }
        }
        .controlSize(.small)
        .padding(.trailing, 6)
    }

    private func refreshRunningApps() {
        runningApps = AppFilterService.runningApps(excluding: Set(chosenBundleIDs))
    }

    private func presentAppPicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.prompt = L10n.appFilterChooseFile

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { continue }
            SettingsEngine.shared.addAppFilterBundleID(bundleID)
        }
    }
}

/// One chosen app: its icon, its name and a button to take it off the list.
private struct ChosenAppRowView: View {
    let bundleID: String
    let isLast: Bool

    var body: some View {
        let name = AppFilterService.displayName(for: bundleID)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Image(nsImage: AppFilterService.icon(for: bundleID, size: 20))
                    .accessibilityHidden(true)

                Text(name)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                    .help(bundleID)

                Spacer()

                Button {
                    SettingsEngine.shared.removeAppFilterBundleID(bundleID)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help(L10n.appFilterRemove)
                .accessibilityLabel(Text("\(L10n.appFilterRemove) \(name)"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if !isLast {
                Divider().padding(.horizontal, 10)
            }
        }
    }
}

#Preview("Settings/App Filter") {
    AppFilterSettingsView()
        .frame(width: 500, height: 600)
}
