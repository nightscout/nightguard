//
//  RootTabView.swift
//  nightguard
//
//  SwiftUI TabView implementation
//

import SwiftUI
import UIKit

// Environment key to track selected tab
private struct SelectedTabKey: EnvironmentKey {
    static let defaultValue: TabIdentifier = .main
}

extension EnvironmentValues {
    var selectedTab: TabIdentifier {
        get { self[SelectedTabKey.self] }
        set { self[SelectedTabKey.self] = newValue }
    }
}

struct RootTabView: View {

    @State private var selectedTab: TabIdentifier

    @Environment(\.scenePhase) private var scenePhase
    @State private var didStart = false
    @State private var startupCompleted = false
    @State private var wasInBackground = false
    @State private var showNewsAfterTour = false
    @State private var showNews = false
    @State private var showAppTour = false
    @State private var showGlobalProPromotion = false
    @ObservedObject private var purchaseManager = PurchaseManager.shared



    @State private var startTourOnConfiguration = false

    init() {
        // Always start from the main tab on a fresh app launch.
        _selectedTab = State(initialValue: .main)

        // Configure tab bar appearance

        let appearance = UITabBarAppearance()

        appearance.configureWithOpaqueBackground()

        appearance.backgroundColor = .black



        // Configure selected item appearance

        appearance.stackedLayoutAppearance.selected.iconColor = .white

        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: UIColor.white]



        // Configure normal item appearance

        appearance.stackedLayoutAppearance.normal.iconColor = .lightGray

        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: UIColor.lightGray]



        UITabBar.appearance().standardAppearance = appearance

        if #available(iOS 15.0, *) {

            UITabBar.appearance().scrollEdgeAppearance = appearance

        }



        // Set tint color

        UITabBar.appearance().tintColor = .white

        UITabBar.appearance().unselectedItemTintColor = .lightGray

    }



    var body: some View {
        let selectionBinding = Binding<TabIdentifier>(
            get: { self.selectedTab },
            set: { newValue in
                print("DEBUG: Selection changing to \(newValue), current: \(self.selectedTab)")
                self.selectedTab = newValue
                UserDefaultsRepository.currentTab.value = newValue
            }
        )
        
        return TabView(selection: selectionBinding) {
            // Main Tab
            MainView()
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    print("DEBUG: MainView onAppear. selectedTab: \(self.selectedTab)")
                    if self.selectedTab == .main { forcePortrait() }
                }
                .environment(\.selectedTab, selectedTab)
                .tabItem {
                    Image("Main")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Main", comment: "Main tab"))
                        .accessibilityIdentifier("tab_main")
                }
                .tag(TabIdentifier.main)

            // Alarms Tab
            NavigationView {
                    AlarmView()
                }
                .accentColor(Color.nightguardAccent)
                .navigationViewStyle(StackNavigationViewStyle())
                .onAppear {
                    if self.selectedTab == .alarms { forcePortrait() }
                }
                .tabItem {
                    Image("Alarm")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Alarms", comment: "Alarms tab"))
                        .accessibilityIdentifier("tab_alarms")
                }
                .tag(TabIdentifier.alarms)

            // Care Tab
            CareView(selectedTab: selectionBinding)
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    if self.selectedTab == .care { forcePortrait() }
                }
                .tabItem {
                    Image("Care")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Care", comment: "Care tab"))
                        .accessibilityIdentifier("tab_care")
                }
                .tag(TabIdentifier.care)

            // Duration Tab
            DurationView(selectedTab: selectionBinding)
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    print("DEBUG: DurationView onAppear. selectedTab: \(self.selectedTab)")
                    if self.selectedTab == .duration { forcePortrait() }
                }
                .tabItem {
                    Image(systemName: "clock.arrow.circlepath")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Duration", comment: "Duration tab"))
                        .accessibilityIdentifier("tab_duration")
                }
                .tag(TabIdentifier.duration)

            // Stats Tab
            StatsView()
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    print("DEBUG: StatsView onAppear. selectedTab: \(self.selectedTab)")
                    // Selecting an item from the system More list can present
                    // Stats before the SwiftUI selection binding is updated.
                    // Synchronize it asynchronously so the TabView does not
                    // restore the previously selected More item (Preferences)
                    // when the landscape geometry update completes.
                    if self.selectedTab != .stats {
                        let selectedTabAtAppearance = self.selectedTab
                        DispatchQueue.main.async {
                            guard self.selectedTab == selectedTabAtAppearance || self.selectedTab == .stats else { return }
                            if self.selectedTab != .stats {
                                self.selectedTab = .stats
                                UserDefaultsRepository.currentTab.value = .stats
                            }
                            forceLandscape()
                        }
                    } else {
                        forceLandscape()
                    }
                }
                .tabItem {
                    Image("Stats")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Stats", comment: "Stats tab"))
                        .accessibilityIdentifier("tab_stats")
                }
                .tag(TabIdentifier.stats)

            ReportView()
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    let selectedTabAtAppearance = self.selectedTab
                    DispatchQueue.main.async {
                        guard self.selectedTab == selectedTabAtAppearance || self.selectedTab == .report else { return }
                        if self.selectedTab != .report {
                            self.selectedTab = .report
                            UserDefaultsRepository.currentTab.value = .report
                        }
                        forcePortrait()
                    }
                }
                .tabItem {
                    Image(systemName: "doc.richtext")
                    Text(NSLocalizedString("Report", comment: "Report tab"))
                        .accessibilityIdentifier("tab_report")
                }
                .tag(TabIdentifier.report)

            // Preferences Tab
            PrefsView()
                .accentColor(Color.nightguardAccent)
                .onAppear {
                    print("DEBUG: PrefsView onAppear. selectedTab: \(self.selectedTab)")
                    let selectedTabAtAppearance = self.selectedTab
                    DispatchQueue.main.async {
                        guard self.selectedTab == selectedTabAtAppearance || self.selectedTab == .prefs else { return }
                        if self.selectedTab != .prefs {
                            self.selectedTab = .prefs
                            UserDefaultsRepository.currentTab.value = .prefs
                        }
                        forcePortrait()
                    }
                }
                .tabItem {
                    Image("Prefs")
                        .renderingMode(.template)
                    Text(NSLocalizedString("Preferences", comment: "Preferences tab"))
                }
                .accessibilityIdentifier("tab_prefs")
                .tag(TabIdentifier.prefs)

            // Subscription tabs are intentionally placed next to Preferences so
            // they also appear as top-level entries in the tab bar's More menu.
            if purchaseManager.isMaxAccessAvailable {
                subscriptionTab(initialPromotion: .max, tab: .subscribeMax, title: "Thank You for Your Support", icon: "heart.fill")
            } else {
                subscriptionTab(
                    initialPromotion: .pro,
                    tab: .subscribePro,
                    title: purchaseManager.hasProFeatureAccess ? "Thank You for Your Support" : "Pro Subscription Information",
                    icon: purchaseManager.hasProFeatureAccess ? "heart.fill" : "star.circle"
                )
                subscriptionTab(initialPromotion: .max, tab: .subscribeMax, title: "Max Subscription Information", icon: "bolt.circle")
            }
        }
        .accentColor(.white)
        .onAppear {
            guard !didStart else { return }
            didStart = true
            checkAndShowDisclaimerAndThen { versionNoticePresented in
                let appTourSeen = UserDefaultsRepository.appTourSeen.value
                let needsConfiguration = UserDefaultsRepository.baseUri.value.isEmpty

                if !appTourSeen || needsConfiguration {
                    showNewsAfterTour = !versionNoticePresented
                    startTourOnConfiguration = appTourSeen
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        showAppTour = true
                        startupCompleted = true
                    }
                } else {
                    startupCompleted = true
                    if !versionNoticePresented {
                        presentUnreadNews()
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                wasInBackground = true
            } else if phase == .active, wasInBackground {
                wasInBackground = false
                if startupCompleted, rootViewController?.presentedViewController == nil {
                    presentUnreadNews()
                }
            }
        }
        .modifier(NewsAlert(isPresented: $showNews))
        .onReceive(NotificationCenter.default.publisher(for: .showProPromotionRequest)) { _ in
            guard PurchaseManager.shared.isMaxStatusResolved, !PurchaseManager.shared.hasProFeatureAccess else {
                return
            }

            showGlobalProPromotion = true
        }
        .sheet(isPresented: $showAppTour, onDismiss: {
            if showNewsAfterTour {
                showNewsAfterTour = false
                presentUnreadNews()
            }
        }) {
            AppTourView(isPresented: $showAppTour, startOnConfiguration: startTourOnConfiguration)
        }
        .sheet(isPresented: $showGlobalProPromotion) {
            ProPromotionView(
                onRemindLater: {
                    UserDefaultsRepository.markProPromotionSeen()
                }
            )
        }
    }
    
    private func presentUnreadNews() {
        guard !showAppTour, !showGlobalProPromotion, NewsAlert.hasUnreadNews else { return }
        showNews = true
    }

    private var rootViewController: UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?
            .rootViewController
    }

    private func checkAndShowDisclaimerAndThen(completion: @escaping (Bool) -> Void) {
        let versionNumber: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
        let showOnceKey = "showedWarningIn\(versionNumber)"
        
        if UserDefaultsRepository.disclaimerSeen.value || UserDefaults.standard.bool(forKey: showOnceKey) {
            completion(false)
            return
        }
        
        // Show Alert
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if let rootViewController {
                rootViewController.showAcceptDeclineAlert(title: NSLocalizedString("Disclaimer!", comment: "Disclaimer Popup Title"), message:
                NSLocalizedString("Don't use this App for medical decisions! It comes with absolutely NO WARRANTY. It is maintained by volunteers only. Use it at your own risk!", comment: "Disclaimer Popup Message"),
                      showOnceKey: showOnceKey,
                      onAccept: { completion(true) })
            } else {
                completion(false)
            }
        }
    }
    
    private func forcePortrait() {
        AppDelegate.updateOrientationLock(.portrait, rotateTo: .portrait)
    }

    private func forceLandscape() {
        AppDelegate.updateOrientationLock(.landscape, rotateTo: .landscapeRight)
    }

    private func subscriptionTab(initialPromotion: PromotionFocus, tab: TabIdentifier, title: String, icon: String) -> some View {
        ProPromotionView(initialPromotion: initialPromotion, showsRemindLater: false)
            .accentColor(Color.nightguardAccent)
            .onAppear {
                let selectedTabAtAppearance = self.selectedTab
                DispatchQueue.main.async {
                    guard self.selectedTab == selectedTabAtAppearance || self.selectedTab == tab else { return }
                    if self.selectedTab != tab {
                        self.selectedTab = tab
                        UserDefaultsRepository.currentTab.value = tab
                    }
                    forcePortrait()
                }
            }
            .tabItem {
                Image(systemName: icon)
                Text(NSLocalizedString(title, comment: "Subscription tab"))
            }
            .tag(tab)
    }
}

// MARK: - UIKit View Controllers wrapped in SwiftUI
// All view controllers have been converted to native SwiftUI views

// MARK: - Preview

struct RootTabView_Previews: PreviewProvider {
    static var previews: some View {
        RootTabView()
    }
}
