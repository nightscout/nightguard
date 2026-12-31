//
//  PrefsView.swift
//  nightguard
//
//  SwiftUI version of PrefsViewController
//

import SwiftUI
import WidgetKit

struct PrefsView: View {
    @State private var nightscoutURL = UserDefaultsRepository.baseUri.value
    @State private var forceV1API = UserDefaultsRepository.forceV1API.value
    @State private var apiToken = UserDefaultsRepository.nightscoutToken
    @State private var manuallySetUnits = UserDefaultsRepository.manuallySetUnits.value
    @State private var selectedUnits = UserDefaultsRepository.units.value
    @State private var keepScreenActive = SharedUserDefaultsRepository.screenlockSwitchState.value
    @State private var dimScreenWhenIdle = UserDefaultsRepository.dimScreenWhenIdle.value
    @State private var showStats = UserDefaultsRepository.showStats.value
    @State private var showCareAndLoopData = UserDefaultsRepository.showCareAndLoopData.value
    @State private var showYesterdaysBgs = UserDefaultsRepository.showYesterdaysBgs.value
    @State private var checkBGEveryMinute = UserDefaultsRepository.checkBGEveryMinute.value
    @State private var showBGOnAppBadge = SharedUserDefaultsRepository.showBGOnAppBadge.value
    @State private var appleHealthSync = AppleHealthService.singleton.isAuthorized()

    @State private var showKeepScreenActiveAlert = false
    @State private var showAppleHealthAlert = false
    @State private var showURLErrorAlert = false
    @State private var showReloadTodayAlert = false
    @State private var urlErrorMessage = ""
    @State private var isValidatingURL = false
    @State private var showNews = false
    @State private var showAppTour = false
    @State private var promotionFocus: PromotionFocus?
    @State private var lastSavedNightscoutURL = UserDefaultsRepository.baseUri.value
    @State private var lastSavedAPIToken = UserDefaultsRepository.nightscoutToken
    @State private var credentialValidationGeneration = 0

    @ObservedObject var purchaseManager = PurchaseManager.shared
    
    var body: some View {
        NavigationView {
            Form {
                NightscoutSectionView(
                    nightscoutURL: $nightscoutURL,
                    forceV1API: $forceV1API,
                    apiToken: $apiToken,
                    isValidatingURL: $isValidatingURL,
                    urlErrorMessage: $urlErrorMessage,
                    validateAndSaveURL: saveCredentialsIfChanged
                )

                .onChange(of: forceV1API) { _, newValue in
                    UserDefaultsRepository.forceV1API.value = newValue
                    NotificationCenter.default.post(name: .nightscoutDataRefreshRequested, object: nil)
                    WidgetCenter.shared.reloadAllTimelines()
                }

                Section(header: Text(NSLocalizedString("Data", comment: "Data settings section"))) {
                    Button {
                        showReloadTodayAlert = true
                    } label: {
                        Label(
                            NSLocalizedString("Reload today's data", comment: "Reload today's Nightscout data button"),
                            systemImage: "arrow.clockwise"
                        )
                    }
                    .disabled(nightscoutURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("reload_today_button")

                    Text(NSLocalizedString(
                        "Deletes only local values for today. Nightscout data is not changed.",
                        comment: "Description for local data reload"
                    ))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                
                UnitsSectionView(
                    manuallySetUnits: $manuallySetUnits,
                    selectedUnits: $selectedUnits,
                    onUnitsChanged: validateAndSaveURL
                )
                
                ScreenSectionView(
                    keepScreenActive: $keepScreenActive,
                    dimScreenWhenIdle: $dimScreenWhenIdle,
                    showKeepScreenActiveAlert: $showKeepScreenActiveAlert
                )
                
                DisplayOptionsSectionView(
                    showStats: $showStats,
                    showCareAndLoopData: $showCareAndLoopData,
                    showYesterdaysBgs: $showYesterdaysBgs,
                    checkBGEveryMinute: $checkBGEveryMinute,
                    showBGOnAppBadge: $showBGOnAppBadge,
                    appleHealthSync: $appleHealthSync,
                    showAppleHealthAlert: $showAppleHealthAlert
                )
                
                ProFeaturesSectionView(
                    purchaseManager: purchaseManager,
                    promotionFocus: $promotionFocus
                )

                Section {
                    HStack {
                        Spacer()
                        Button(NSLocalizedString("Start App Tour", comment: "Button to start the app tour")) {
                            showAppTour = true
                        }
                        Spacer()
                    }
                }

                if NewsAlert.hasActiveNews {
                    Section {
                        Button {
                            showNews = true
                        } label: {
                            Label("News", systemImage: "newspaper")
                        }
                    }
                }

                Section(header: Text(NSLocalizedString("Legal", comment: "Legal section header"))) {
                    Link(NSLocalizedString("Terms of Use (EULA)", comment: "Link to Terms of Use"), destination: URL(string: "https://sportmeo.com/de/bedingungen")!)
                    Link(NSLocalizedString("Privacy Policy", comment: "Link to Privacy Policy"), destination: URL(string: "https://sportmeo.com/de/bedingungen#nutzungsbedingungen")!)
                }
                
                Section(header: Text("Debug")) {
                    NavigationLink(destination: LogsView()) {
                        HStack {
                            Image(systemName: "doc.text")
                            Text("View Logs")
                            Spacer()
                            Text("\(AppLogger.singleton.logs.count)")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(versionString())
                            .foregroundColor(.secondary)
                    }
                }
            }
            .accentColor(Color.nightguardAccent)
            .modifier(NewsAlert(isPresented: $showNews))
            .navigationTitle("Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if !purchaseManager.isMaxAccessAvailable {
                    await purchaseManager.refreshMaxStatusIfNeeded(force: true)
                }
            }
            .onAppear {
                loadCurrentValues()
            }
            .onDisappear {
                saveCredentialsIfChanged()
            }
            .alert("ARE YOU SURE?", isPresented: $showKeepScreenActiveAlert) {
                Button("No", role: .cancel) {
                    keepScreenActive = true
                }
                Button("Yes", role: .destructive) {
                    SharedUserDefaultsRepository.screenlockSwitchState.value = false
                }
            } message: {
                Text("Keep this switch ON to disable the screenlock and prevent the app to get stopped!")
            }
            .alert("Synchronize with Apple Health", isPresented: $showAppleHealthAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Revoke access in Apple Health")
            }
            .alert("Error", isPresented: $showURLErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(urlErrorMessage)
            }
            .alert(
                NSLocalizedString("Reload today's data?", comment: "Reload today's data confirmation title"),
                isPresented: $showReloadTodayAlert
            ) {
                Button("Cancel", role: .cancel) {}
                Button(
                    NSLocalizedString("Delete local data and reload", comment: "Confirm local data reload"),
                    role: .destructive
                ) {
                    reloadTodaysData()
                }
            } message: {
                Text(NSLocalizedString(
                    "Today's locally cached glucose values and treatments will be removed and fetched again from Nightscout.",
                    comment: "Reload today's data confirmation message"
                ))
            }
            .sheet(isPresented: $showAppTour, onDismiss: {
                loadCurrentValues()
            }) {
                AppTourView(isPresented: $showAppTour)
            }
            .sheet(item: $promotionFocus) { promotionFocus in
                ProPromotionView(
                    initialPromotion: promotionFocus,
                    onRemindLater: {
                        UserDefaultsRepository.markProPromotionSeen()
                    }
                )
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: - Helper Methods
    
    private func loadCurrentValues() {
        nightscoutURL = UserDefaultsRepository.baseUri.value
        forceV1API = UserDefaultsRepository.forceV1API.value
        apiToken = UserDefaultsRepository.nightscoutToken
        lastSavedNightscoutURL = nightscoutURL
        lastSavedAPIToken = apiToken
        manuallySetUnits = UserDefaultsRepository.manuallySetUnits.value
        selectedUnits = UserDefaultsRepository.units.value
        keepScreenActive = SharedUserDefaultsRepository.screenlockSwitchState.value
        dimScreenWhenIdle = UserDefaultsRepository.dimScreenWhenIdle.value
        showStats = UserDefaultsRepository.showStats.value
        showCareAndLoopData = UserDefaultsRepository.showCareAndLoopData.value
        showYesterdaysBgs = UserDefaultsRepository.showYesterdaysBgs.value
        checkBGEveryMinute = UserDefaultsRepository.checkBGEveryMinute.value
        showBGOnAppBadge = SharedUserDefaultsRepository.showBGOnAppBadge.value
        appleHealthSync = AppleHealthService.singleton.isAuthorized()
    }

    private func versionString() -> String {
        let versionNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "V\(versionNumber).\(buildNumber)"
    }

    private func validateAndSaveURL() {
        credentialValidationGeneration += 1
        let validationGeneration = credentialValidationGeneration
        var urlString = nightscoutURL.trimmingCharacters(in: .whitespaces)

        // Add protocol if missing
        if !urlString.isEmpty && (urlString.contains("/") || urlString.contains(".") || urlString.contains(":")) && !urlString.contains("http") {
            urlString = "https://" + urlString
            nightscoutURL = urlString
        }

        guard !urlString.isEmpty, let url = URL(string: urlString) else {
            isValidatingURL = false
            return
        }

        isValidatingURL = true
        urlErrorMessage = ""

        guard UserDefaultsRepository.setNightscoutCredentials(baseURL: url, token: apiToken) else {
            isValidatingURL = false
            urlErrorMessage = NSLocalizedString("The API token could not be stored securely.", comment: "Keychain storage error")
            return
        }
        nightscoutURL = UserDefaultsRepository.baseUri.value
        apiToken = UserDefaultsRepository.nightscoutToken
        lastSavedNightscoutURL = nightscoutURL
        lastSavedAPIToken = apiToken
        UserDefaultSyncMessage().send()

        // Reset cache and data
        NightscoutCacheService.singleton.resetCache()
        NightscoutDataRepository.singleton.storeTodaysBgData([])
        NightscoutDataRepository.singleton.storeYesterdaysBgData([])
        NightscoutDataRepository.singleton.storeCurrentNightscoutData(NightscoutData())

        retrieveAndStoreNightscoutUnits { error in
            DispatchQueue.main.async {
                guard validationGeneration == credentialValidationGeneration else { return }
                isValidatingURL = false

                if let error = error {
                    urlErrorMessage = error.localizedDescription
                } else {
                    urlErrorMessage = ""
                    addUriToHistory(url: UserDefaultsRepository.baseUri.value)
                }
            }
        }
    }

    private func saveCredentialsIfChanged() {
        let trimmedURL = nightscoutURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedToken = apiToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedURL != lastSavedNightscoutURL || trimmedToken != lastSavedAPIToken else {
            return
        }
        validateAndSaveURL()
    }

    private func reloadTodaysData() {
        NightscoutCacheService.singleton.resetTodaysData()
        TreatmentsStream.singleton.resetForReload()
        UserDefaultsRepository.treatments.value = []
        NotificationCenter.default.post(name: .nightscoutDataRefreshRequested, object: nil)
    }

    private func retrieveAndStoreNightscoutUnits(completion: @escaping (Error?) -> Void) {
        if UserDefaultsRepository.manuallySetUnits.value {
            completion(nil)
            return
        }

        NightscoutService.singleton.readStatus { (result: NightscoutRequestResult<Units>) in
            switch result {
            case .data(let units):
                DispatchQueue.main.async {
                    UserDefaultsRepository.units.value = units
                    selectedUnits = units
                }
                completion(nil)
            case .error(let error):
                completion(error)
            }
        }
    }

    private func addUriToHistory(url: String) {
        guard !url.isEmpty else { return }

        var nightscoutUris = UserDefaultsRepository.nightscoutUris.value
        if !nightscoutUris.contains(url) {
            nightscoutUris.insert(url, at: 0)

            // Limit to 5 URIs
            while nightscoutUris.count > 5 {
                nightscoutUris.removeLast()
            }

            UserDefaultsRepository.nightscoutUris.value = nightscoutUris
        }
    }
}

#Preview {
    PrefsView()
}

struct NewsAlert: ViewModifier {
    // Set a new edition ID when publishing new content in this alert.
    private static let currentEdition: String? = nil
    private static let confirmationKey = "confirmedNewsEdition"

    static var hasActiveNews: Bool {
        currentEdition != nil
    }

    static var hasUnreadNews: Bool {
        guard let currentEdition else { return false }
        return UserDefaults.standard.string(forKey: confirmationKey) != currentEdition
    }

    @Binding var isPresented: Bool
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        let isShowingNews = isPresented && Self.hasActiveNews

        content
            .accessibilityHidden(isShowingNews)
            .overlay {
                if isShowingNews {
                    ZStack {
                        Color.black.opacity(0.5)
                            .ignoresSafeArea()

                        VStack(spacing: 0) {
                            VStack(spacing: 8) {
                                Text("News")
                                    .font(.headline)
                                    .accessibilityAddTraits(.isHeader)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .padding(.horizontal, 44)
                                    .overlay(alignment: .trailing) {
                                        NewsCloseButton(isPresented: $isPresented)
                                            .frame(width: 44, height: 44)
                                    }
                                Text("News.Christmas2026.Message")
                                    .font(.subheadline)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(20)

                            newsButton("News.Christmas2026.RedeemPro", color: .blue) {
                                openURL(redemptionURL(code: "XMASPRO26"))
                            }
                            newsButton("News.Christmas2026.RedeemMax", color: .blue) {
                                openURL(redemptionURL(code: "XMASMAX26"))
                            }
                            newsButton("News.Confirm", color: .nightguardAccent) {
                                UserDefaults.standard.set(Self.currentEdition, forKey: Self.confirmationKey)
                            }
                            newsButton("News.CloseForNow", color: .nightguardAccent) {}
                        }
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
                        .frame(maxWidth: 340)
                        .padding(20)
                        .accessibilityAddTraits(.isModal)
                    }
                }
            }
    }

    private func newsButton(_ title: LocalizedStringKey, color: Color, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                isPresented = false
                action()
            } label: {
                Text(title)
                    .foregroundStyle(color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.horizontal, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func redemptionURL(code: String) -> URL {
        URL(string: "https://apps.apple.com/redeem?ctx=offercodes&id=1116430352&code=\(code)")!
    }
}

private struct NewsCloseButton: UIViewRepresentable {
    @Binding var isPresented: Bool

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .close)
        button.accessibilityLabel = NSLocalizedString("News.CloseForNow", comment: "")
        button.addAction(UIAction { _ in
            isPresented = false
        }, for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}
