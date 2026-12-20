import SwiftUI
import KeyboardShortcuts

enum SettingsTab: String, CaseIterable {
    case general
    case sound
    case apps
    case soundpacks
    case shortcuts
    case utilities
    case keyOverlay
    
    /// Key of the tab's raw value in a `.settingsTabRequested` notification
    static let userInfoKey = "tab"

    var localizedName: String {
        switch self {
        case .general: return L10n.general
        case .sound: return L10n.sound
        case .apps: return L10n.apps
        case .soundpacks: return L10n.soundpacks
        case .shortcuts: return L10n.shortcuts
        case .utilities: return L10n.utilities
        case .keyOverlay: return L10n.keyOverlay
        }
    }
    
    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .sound: return "speaker.wave.2.fill"
        case .apps: return "square.grid.2x2.fill"
        case .soundpacks: return "music.note.list"
        case .shortcuts: return "command"
        case .utilities: return "wrench.and.screwdriver.fill"
        case .keyOverlay: return "keyboard"
        }
    }
}

struct SidebarModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

struct SettingsView: View {
    @State private var selectedTab: SettingsTab
    @State private var columnVisibility: NavigationSplitViewVisibility = .doubleColumn
    @State private var refreshID = UUID()

    init(initialTab: SettingsTab = .general) {
        _selectedTab = State(initialValue: initialTab)
    }
    
    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(SettingsTab.allCases, id: \.self, selection: $selectedTab) { tab in
                NavigationLink(value: tab) {
                    SidebarRowView(tab: tab, isSelected: selectedTab == tab)
                }
                .accessibilityLabel(Text(tab.localizedName))
            }
            .listStyle(.sidebar)
            .frame(width: 215)
            .modifier(SidebarModifier())
        } detail: {
            switch selectedTab {
            case .general:
                GeneralSettingsView()
            case .sound:
                SoundSettingsView()
            case .apps:
                AppFilterSettingsView()
            case .soundpacks:
                SoundpacksSettingsView()
            case .shortcuts:
                ShortcutsSettingsView()
            case .utilities:
                UtilitiesSettingsView()
            case .keyOverlay:
                KeyOverlaySettingsView()
            }
        }
        .id(refreshID)
        .frame(minWidth: 715, maxWidth: 715, minHeight: 470, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Color.clear.frame(width: 0, height: 0)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .languageDidChange)) { _ in
            refreshID = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabRequested)) { notification in
            if let raw = notification.userInfo?[SettingsTab.userInfoKey] as? String,
               let tab = SettingsTab(rawValue: raw) {
                selectedTab = tab
            }
        }
    }
}

#Preview("Settings") {
    SettingsView()
}

