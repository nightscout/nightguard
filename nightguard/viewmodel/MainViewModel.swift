//
//  MainViewModel.swift
//  nightguard
//
//  Unified MainViewModel for iOS and watchOS
//  Based on the better-crafted watch version with iOS enhancements
//

import Foundation
import SwiftUI
import SpriteKit
#if os(watchOS)
import WatchConnectivity
import WidgetKit
#endif
#if os(iOS)
import Combine
#endif

struct ChartAutoScrollPolicy {
    let inactivityInterval: TimeInterval
    private(set) var lastInteractionDate: Date? = nil
    private var earliestScrollDate = Date.distantPast

    init(inactivityInterval: TimeInterval = 10) {
        self.inactivityInterval = inactivityInterval
    }

    mutating func recordInteraction(at date: Date = Date()) {
        lastInteractionDate = date
    }

    mutating func reset(initialDelay: TimeInterval = 0, at date: Date = Date()) {
        lastInteractionDate = nil
        earliestScrollDate = initialDelay > 0 ? date.addingTimeInterval(initialDelay) : .distantPast
    }

    func remainingDelay(at date: Date = Date()) -> TimeInterval {
        let interactionDelay = lastInteractionDate.map {
            inactivityInterval - date.timeIntervalSince($0)
        } ?? 0
        return max(0, max(earliestScrollDate.timeIntervalSince(date), interactionDelay))
    }
}

// Owned by the persistent model, not by a transient SwiftUI View value.
// All calls and the deferred action run on the main queue.
final class DeferredAppearanceRefresh {
    static let delay: TimeInterval = 0.5
    private var workItem: DispatchWorkItem?
    private var generation = 0

    var isPending: Bool { workItem != nil }

    func schedule(after delay: TimeInterval = DeferredAppearanceRefresh.delay, action: @escaping () -> Void) {
        cancel()
        let scheduledGeneration = generation
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == scheduledGeneration else { return }
            self.workItem = nil
            action()
        }
        workItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func cancel() {
        generation += 1
        workItem?.cancel()
        workItem = nil
    }

    deinit { workItem?.cancel() }
}

class MainViewModel: ObservableObject, Identifiable {

    // MARK: - Published Properties - Current Nightscout Data
    @Published var nightscoutData: NightscoutData?

    // MARK: - Published Properties - Colors
    @Published var sgvColor = Color.white
    @Published var sgvDeltaColor = Color.white
    @Published var arrowColor = Color.white
    @Published var timeColor = Color.white
    @Published var uploaderBatteryColor: Color = Color.white

    // MARK: - Published Properties - Care Data with Colors
    @Published var cannulaAgeString: String?
    @Published var cannulaAgeColor: Color = Color.white
    @Published var sensorAgeString: String?
    @Published var sensorAgeColor: Color = Color.white
    @Published var batteryAgeString: String?
    @Published var batteryAgeColor: Color = Color.white

    // MARK: - Published Properties - Device Status
    @Published var reservoir: String = "?U"
    @Published var reservoirColor: Color = Color.white
    @Published var activeProfile: String = "---"
    @Published var temporaryBasal: String = "---"
    @Published var temporaryTarget: String = "---"

    // MARK: - Published Properties - IOB/COB (iOS specific but harmless on watch)
    @Published var cobValue: String = "0g"
    @Published var iobValue: String = "0.0U"

    // MARK: - Published Properties - UI State
    @Published var error: Error?
    @Published var active: Bool = false
    @Published var alarmRuleMessage: String = ""
    @Published var showCareAndLoopData: Bool = true

    // MARK: - Published Properties - Chart
    @Published var skScene: ChartScene
    @Published var cachedTodaysBgValues: [BloodSugar] = []
    @Published var cachedYesterdaysBgValues: [BloodSugar] = []

    // Chart auto-follow is shared by iOS and watchOS. The platform-specific
    // visibility checks live in chartCanAutoScroll below.
    private var chartAutoScrollPolicy = ChartAutoScrollPolicy()
    private var chartAutoScrollWorkItem: DispatchWorkItem?
    private var isChartVisible = false

    #if os(watchOS)
    // MARK: - Watch-Specific Properties
    private let appearanceRefresh = DeferredAppearanceRefresh()
    private var needsAppearanceRefresh = false
    private var crownTimeout: DispatchWorkItem?

    enum CrownMode {
        case scroll
        case zoom
        case select
    }

    @Published var crownMode: CrownMode = .scroll

    var crownScrolls: Bool {
        crownMode == .scroll
    }
    #endif

    #if os(iOS)
    // MARK: - iOS-Specific Properties
    @Published var bgValue: String = "---"
    @Published var bgColor: Color = .white
    @Published var deltaValue: String = "---"
    @Published var deltaArrows: String = "-"
    @Published var deltaColor: Color = .white
    @Published var timeValue: String = "--:--"
    @Published var lastUpdateValue: String = "0min"
    @Published var lastUpdateColor: Color = .white
    @Published var batteryValue: String = "100%"
    @Published var batteryColor: Color = .white
    @Published var reservoirValue: String = "---"
    @Published var errorToastMessage: String = ""
    @Published var showErrorToast: Bool = false
    @Published var showStatsPanelView: Bool = true
    @Published var showSnoozeSlider: Bool = true
    @Published var slideToSnoozeHeight: CGFloat = 80
    @Published var snoozeButtonText: String = "snooze"
    @Published var lowPredictionText: String = ""

    // Track if view is currently visible
    var isVisible: Bool = false

    // Timer for periodic updates
    private var timer: Timer?
    private let timeInterval: TimeInterval = 30.0

    // Cancellables
    private var cancellables = Set<AnyCancellable>()
    private var observationTokens = [ObservationToken]()
    private var shouldSuppressLocalAlarmUntilRefreshCompletes = false
    private var hasEnteredBackground = false
    private var activationSnoozeEvaluationWorkItem: DispatchWorkItem?
    private var dismissedErrorToastToken: String?
    #endif

    // MARK: - Initialization
    init() {
        showCareAndLoopData = UserDefaultsRepository.showCareAndLoopData.value

        #if os(watchOS)
        let bounds = WKInterfaceDevice.current().screenBounds
        let chartSceneHeight = MainViewModel.determineSceneHeightFromCurrentWatchType(interfaceBounds: bounds)
        skScene = ChartScene(size: CGSize(width: bounds.width, height: chartSceneHeight), newCanvasWidth: bounds.width * 4, useContrastfulColors: false, showYesterdaysBgs: UserDefaultsRepository.showYesterdaysBgs.value)
        #else
        // ChartSKView supplies the actual size on its first layout.
        let defaultSize = CGSize(width: 400, height: 400)
        skScene = ChartScene(size: defaultSize, newCanvasWidth: 2048, useContrastfulColors: false, showYesterdaysBgs: UserDefaultsRepository.showYesterdaysBgs.value)
        setupiOSObservers()
        loadiOSInitialData()
        #endif

        // Read stored historical data
        TreatmentsStream.singleton.restoreTreatments(UserDefaultsRepository.treatments.value)

        refreshData(forceRefresh: true, moveToLatestValue: true)

        alarmRuleMessage = determineInfoLabel()

        #if os(iOS)
        // Listen to alarm snoozing & play/stop alarm accordingly
        AlarmRule.onSnoozeTimestampChanged = { [weak self] in
            self?.evaluateAlarmActivationState()
        }

        // Re-evaluate after the startup delay (10s) just in case a refresh fails or takes longer
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.5) { [weak self] in
            self?.evaluateAlarmActivationState()
        }
        #endif
    }

    #if os(iOS)
    // MARK: - iOS Setup
    private func setupiOSObservers() {
        UserDefaultsRepository.showStats.observeChanges { [weak self] value in
            self?.showStatsPanelView = value
        }

        UserDefaultsRepository.showCareAndLoopData.observeChanges { [weak self] value in
            self?.showCareAndLoopData = value
        }

        observationTokens.append(AlarmRule.areAlertsGenerallyDisabled.observeChanges { [weak self] value in
            self?.showSnoozeSlider = !value
            self?.slideToSnoozeHeight = value ? 0 : 80
        })

        observationTokens.append(UserDefaultsRepository.upperBound.observeChanges { [weak self] _ in
            self?.repaintChartWithCurrentData()
        })

        observationTokens.append(UserDefaultsRepository.lowerBound.observeChanges { [weak self] _ in
            self?.repaintChartWithCurrentData()
        })

        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }

                self.hasEnteredBackground = true
                self.shouldSuppressLocalAlarmUntilRefreshCompletes = true
                self.stopTimer()
                self.chartDidResignActive()
                AlarmSound.stop()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }

                self.scheduleEvaluationAfterActivationSnooze()

                if self.hasEnteredBackground {
                    self.hasEnteredBackground = false
                    self.shouldSuppressLocalAlarmUntilRefreshCompletes = true

                    if self.isVisible {
                        self.startTimer(forceRepaint: true, forceDataRefresh: true)
                    }
                    self.chartDidBecomeActive()
                } else {
                    self.chartDidBecomeActive()
                    // AppDelegate installs a fresh 10-second local snooze for
                    // every activation, including temporary inactive states.
                    self.evaluateAlarmActivationState()
                }
            }
            .store(in: &cancellables)
    }

    private func loadiOSInitialData() {
        showStatsPanelView = UserDefaultsRepository.showStats.value
        showCareAndLoopData = UserDefaultsRepository.showCareAndLoopData.value
        showSnoozeSlider = !AlarmRule.areAlertsGenerallyDisabled.value
        slideToSnoozeHeight = AlarmRule.areAlertsGenerallyDisabled.value ? 0 : 80
        updateSnoozeButtonText()
    }

    // MARK: - iOS Timer Management
    func startTimer(forceRepaint: Bool = false, forceDataRefresh: Bool = false) {
        timer?.invalidate()

        doPeriodicUpdate(forceRepaint: forceRepaint, forceDataRefresh: forceDataRefresh)

        timer = Timer.scheduledTimer(withTimeInterval: timeInterval, repeats: true) { [weak self] _ in
            self?.doPeriodicUpdate(forceRepaint: false, forceDataRefresh: false)
        }
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func doPeriodicUpdate(forceRepaint: Bool, forceDataRefresh: Bool = false) {
        paintCurrentTime()
        refreshData(forceRefresh: forceDataRefresh, moveToLatestValue: forceRepaint)
        AppleHealthService.singleton.sync()
        updateSnoozeButtonText()
    }

    func handleVisibilityChange(isVisible: Bool) {
        let wasInvisible = !self.isVisible
        self.isVisible = isVisible

        if isVisible && wasInvisible {
            chartDidAppear()
            startTimer(
                forceRepaint: true,
                forceDataRefresh: shouldSuppressLocalAlarmUntilRefreshCompletes
            )
        } else if !isVisible {
            chartDidDisappear()
            stopTimer()
        }
    }

    private func paintCurrentTime() {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        timeValue = formatter.string(from: Date())
    }

    func dismissErrorToast() {
        dismissedErrorToastToken = errorToastMessage
        withAnimation(.easeInOut(duration: 0.2)) {
            showErrorToast = false
        }
    }

    private func presentErrorToast(message: String) {
        errorToastMessage = message

        guard dismissedErrorToastToken != message else {
            showErrorToast = false
            return
        }

        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            showErrorToast = true
        }
    }

    private func clearErrorToast() {
        dismissedErrorToastToken = nil

        withAnimation(.easeInOut(duration: 0.2)) {
            showErrorToast = false
        }

        errorToastMessage = ""
    }

    func updateSnoozeButtonText() {
        let transientSeconds = AlarmRule.getRemainingTransientLocalAudioSnoozeSeconds()
        if transientSeconds > 0 {
            snoozeButtonText = String(
                format: NSLocalizedString("Snoozed for %ds", comment: "Short automatic snooze in seconds"),
                transientSeconds
            )
        } else if AlarmRule.isSnoozed() {
            let remainingMinutes = AlarmRule.getRemainingSnoozeMinutes()
            snoozeButtonText = String(format: NSLocalizedString("Snoozed for %dmin", comment: ""), remainingMinutes)
        } else {
            snoozeButtonText = NSLocalizedString("snooze", comment: "")
        }
        
        // Use AlarmRule.getAlarmActivationReason to get the text to show on the snooze button
        lowPredictionText = AlarmRule.getAlarmActivationReason(ignoreSnooze: true) ?? ""
    }

    private func scheduleEvaluationAfterActivationSnooze() {
        activationSnoozeEvaluationWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            self?.evaluateAlarmActivationState()
        }
        activationSnoozeEvaluationWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.1, execute: workItem)
    }

    func evaluateAlarmActivationState() {
        let hasActiveAlarm = AlarmRule.isAlarmActivated()
        let applicationState = AlarmSound.applicationStateProvider()

        if Self.shouldPlayLocalAlarm(
            hasActiveAlarm: hasActiveAlarm,
            isAwaitingForegroundRefresh: shouldSuppressLocalAlarmUntilRefreshCompletes,
            applicationState: applicationState
        ) {
            AlarmSound.play()
        } else {
            if !AlarmSound.isTesting {
                AlarmSound.stop()
            }
        }
        updateSnoozeButtonText()
    }

    static func shouldPlayLocalAlarm(
        hasActiveAlarm: Bool,
        isAwaitingForegroundRefresh: Bool,
        applicationState: UIApplication.State
    ) -> Bool {
        hasActiveAlarm
            && !isAwaitingForegroundRefresh
            && AlarmSound.shouldAllowPlayback(applicationState: applicationState)
    }

    private func completeForegroundRefreshCycleIfNeeded() {
        guard shouldSuppressLocalAlarmUntilRefreshCompletes else {
            return
        }

        shouldSuppressLocalAlarmUntilRefreshCompletes = false
    }
    #endif

    #if os(watchOS)
    // MARK: - Watch-Specific Methods

    func watchMainViewDidAppear() {
        chartDidAppear()
        needsAppearanceRefresh = true
        scheduleAppearanceRefresh()
    }

    private func scheduleAppearanceRefresh() {
        appearanceRefresh.schedule { [weak self] in
            guard let self, self.isChartVisible, AppState.isUIActive else { return }
            self.needsAppearanceRefresh = false
            self.refreshData(forceRefresh: false, moveToLatestValue: false)
            // Also defer the phone reply, which can trigger a forced repaint.
            WatchSyncRequestMessage().send()
            AppGroupPreferences.defaults?.set(
                UserDefaultsRepository.units.value.rawValue, forKey: "units")
        }
    }

    func refreshWatchDataIfReady() {
        guard !appearanceRefresh.isPending, !needsAppearanceRefresh else { return }
        refreshData(forceRefresh: false, moveToLatestValue: false)
    }

    // Retrieve data that has been obtained from a background task.
    // Update the UI, Complication and send Notifications
    func pushBackgroundData(newNightscoutData: NightscoutData) {
        calculateColors(nightscoutData: newNightscoutData)
        self.nightscoutData = newNightscoutData
        self.active = false
        updateComplication()
    }

    fileprivate func updateComplication() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    fileprivate static func determineSceneHeightFromCurrentWatchType(interfaceBounds: CGRect) -> CGFloat {
        if (interfaceBounds.height >= 224.0) {
            // Apple Watch 44mm
            return 130.0
        }
        if (interfaceBounds.height >= 195.0) {
            // Apple Watch 42mm
            return 115.0
        }

        // interfaceBounds.height == 170.0
        // Apple Watch 40mm/38mm
        return 115.0
    }

    func cycleCrownMode() {
        let nextMode: CrownMode
        switch crownMode {
        case .scroll:
            nextMode = .zoom
        case .zoom:
            nextMode = UserDefaultsRepository.watchProAccessAvailable.value ? .select : .scroll
        case .select:
            nextMode = .scroll
        }

        setCrownMode(nextMode)
    }

    func setCrownMode(_ mode: CrownMode) {
        if mode == .select && !UserDefaultsRepository.watchProAccessAvailable.value {
            return
        }

        crownMode = mode
        if mode == .select {
            skScene.beginCrownSelection()
        } else {
            skScene.deactivateSelection()
        }
        chartInteractionDidChange()
    }

    private func updateCrownTimeout() {
        crownTimeout?.cancel()
        crownTimeout = nil
        guard crownMode == .select, isChartVisible, AppState.isUIActive else { return }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.crownTimeout = nil
            self.skScene.deactivateSelection()
            self.crownMode = .scroll
            self.reconcileChartAutoScroll()
        }
        crownTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
    }

    func eventuallyNotify() {
        if !AlarmRule.isAlarmActivated() {
            return
        }

        RequestAlarmNotificationMessage().send()
    }

    func eventuallyPlayAlarmSound() {
        if !AlarmRule.isAlarmActivated() {
            return
        }

        if !AppState.isUIActive {
            // We don't like to have alarms e.g. if the watch is on the charger and in background
            // State. So don't play sounds in that case
            return
        }

        // Play an alarm if the app user interface is active on the watch
        WKInterfaceDevice.current().play(.notification)
    }
    #endif

    // MARK: - Shared Chart Auto-Follow

    func chartDidAppear() {
        isChartVisible = true
        #if os(watchOS)
        updateCrownTimeout()
        skScene.stopMovingToLatestValue()
        chartAutoScrollPolicy.reset(initialDelay: DeferredAppearanceRefresh.delay)
        #else
        chartAutoScrollPolicy.reset()
        #endif
        reconcileChartAutoScroll()
    }

    func chartDidDisappear() {
        isChartVisible = false
        cancelChartAutoScroll()
        #if os(watchOS)
        updateCrownTimeout()
        appearanceRefresh.cancel()
        needsAppearanceRefresh = false
        skScene.stopMovingToLatestValue()
        #endif
    }

    func chartDidBecomeActive() {
        #if os(watchOS)
        updateCrownTimeout()
        #endif
        guard chartCanAutoScroll else { return }

        #if os(watchOS)
        // Do not reset a Crown interaction or bypass the appearance delay.
        if appearanceRefresh.isPending {
            reconcileChartAutoScroll()
            return
        }
        if needsAppearanceRefresh {
            chartAutoScrollPolicy.reset(initialDelay: DeferredAppearanceRefresh.delay)
            scheduleAppearanceRefresh()
            reconcileChartAutoScroll()
            return
        }
        #endif
        chartAutoScrollPolicy.reset()
        reconcileChartAutoScroll()
    }

    func chartDidResignActive() {
        cancelChartAutoScroll()
        skScene.stopMovingToLatestValue()
        #if os(watchOS)
        crownTimeout?.cancel()
        crownTimeout = nil
        appearanceRefresh.cancel()
        #endif
    }

    func chartInteractionDidChange() {
        #if os(watchOS)
        updateCrownTimeout()
        #endif
        chartAutoScrollPolicy.recordInteraction()
        skScene.stopMovingToLatestValue()
        reconcileChartAutoScroll()
    }

    func chartDidRepaint() {
        reconcileChartAutoScroll()
    }

    private var chartCanAutoScroll: Bool {
        #if os(watchOS)
        return isChartVisible && AppState.isUIActive
        #else
        return isChartVisible && isVisible
        #endif
    }

    private func reconcileChartAutoScroll(at date: Date = Date()) {
        cancelChartAutoScroll()
        guard chartCanAutoScroll else { return }

        #if os(watchOS)
        guard crownMode != .select else { return }
        #endif
        let remainingDelay = chartAutoScrollPolicy.remainingDelay(at: date)
        guard remainingDelay > 0 else {
            skScene.moveToLatestValue(animated: true)
            return
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.reconcileChartAutoScroll()
        }
        chartAutoScrollWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + remainingDelay, execute: workItem)
    }

    private func cancelChartAutoScroll() {
        chartAutoScrollWorkItem?.cancel()
        chartAutoScrollWorkItem = nil
    }

    // MARK: - Shared Methods

    func refreshData(forceRefresh: Bool, moveToLatestValue: Bool) {
        showCareAndLoopData = UserDefaultsRepository.showCareAndLoopData.value

        NightscoutSyncCoordinator.shared.refreshEntriesAndTreatments(force: forceRefresh) { [weak self] treatments in
            guard let self else { return }
            let treatmentsChanged = TreatmentsStream.singleton.addNewJsonTreatments(jsonTreatments: treatments)
            guard treatmentsChanged else { return }

            UserDefaultsRepository.treatments.value = TreatmentsStream.singleton.treatments
            paintChartData(
                todaysData: cachedTodaysBgValues,
                yesterdaysData: cachedYesterdaysBgValues,
                moveToLatestValue: false
            )
        }
        loadCurrentBgData(forceRefresh: forceRefresh)
        loadCareData()
        loadDeviceStatusData()
        loadChartData(forceRepaint: forceRefresh, moveToLatestValue: moveToLatestValue)

        alarmRuleMessage = determineInfoLabel()

        #if os(watchOS)
        eventuallyPlayAlarmSound()
        #else
        evaluateAlarmActivationState()
        #endif
    }

    func determineInfoLabel() -> String {
        if !AlarmRule.isSnoozed() {
            if let alarmReason = AlarmRule.getAlarmActivationReason() {
                return alarmReason
            } else {
                return ""
            }
        }

        return String(format: NSLocalizedString("Snoozed %dmin", comment: "Snoozed duration on watch"), AlarmRule.getRemainingSnoozeMinutes())
    }

    func loadCurrentBgData(forceRefresh: Bool) {
        // do not call refresh again if not needed
        guard forceRefresh || !NightscoutCacheService.singleton.hasCurrentNightscoutDataPendingRequests else {
            return
        }

        #if os(iOS)
        // Only a request started after the foreground-refresh barrier was raised
        // may release it. This prevents a delayed pre-background callback from
        // enabling playback with stale data.
        let completesPendingForegroundRefresh = shouldSuppressLocalAlarmUntilRefreshCompletes
        #endif

        self.nightscoutData = NightscoutCacheService.singleton.loadCurrentNightscoutData(forceRefresh: forceRefresh) { [unowned self] result in

            guard let result = result else { return }

            dispatchOnMain { [unowned self] in

                guard self.active else { return }

                switch result {
                case .data(let newNightscoutData):
                    if !UserDefaultsRepository.baseUri.value.isEmpty && newNightscoutData.sgv != "---" {
                        UserDefaultsRepository.markReviewFirstSuccessfulUseIfNeeded()
                    }
                    
                    calculateColors(nightscoutData: newNightscoutData)

                    self.nightscoutData = newNightscoutData
                    self.active = false
                    alarmRuleMessage = determineInfoLabel()

                    #if os(watchOS)
                    eventuallyNotify()
                    #else
                    self.clearErrorToast()
                    paintCurrentBgDataiOS(currentNightscoutData: newNightscoutData)

                    if SharedUserDefaultsRepository.showBGOnAppBadge.value {
                        UIApplication.shared.setCurrentBGValueOnAppBadge()
                    }
                    WatchService.singleton.sendToWatchCurrentNightwatchData()
                    
                    // Fresh data may release the refresh barrier, but the
                    // activation snooze must still run for its full 10 seconds.
                    if completesPendingForegroundRefresh {
                        completeForegroundRefreshCycleIfNeeded()
                    }
                    evaluateAlarmActivationState()
                    #endif

                case .error(let error):
                    self.error = error
                    self.active = false

                    #if os(iOS)
                    self.presentErrorToast(message: error.localizedDescription)
                    evaluateAlarmActivationState()
                    #endif
                }
            }
        }

        if let nsData = self.nightscoutData {
            calculateColors(nightscoutData: nsData)

            #if os(iOS)
            paintCurrentBgDataiOS(currentNightscoutData: nsData)
            #endif
        }

        self.active = NightscoutCacheService.singleton.hasCurrentNightscoutDataPendingRequests
    }

    #if os(iOS)
    private func paintCurrentBgDataiOS(currentNightscoutData: NightscoutData) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }

            if currentNightscoutData.sgv == "---" {
                self.bgValue = "---"
            } else {
                self.bgValue = UnitsConverter.mgdlToDisplayUnits(currentNightscoutData.sgv)
            }

            self.bgColor = self.sgvColor
            self.deltaColor = self.sgvDeltaColor
            self.lastUpdateColor = self.timeColor

            self.deltaValue = UnitsConverter.mgdlToDisplayUnitsWithSign("\(currentNightscoutData.bgdelta)")
            self.deltaArrows = currentNightscoutData.bgdeltaArrow

            self.lastUpdateValue = currentNightscoutData.timeString

            self.batteryValue = currentNightscoutData.battery
            self.batteryColor = self.uploaderBatteryColor

            if !currentNightscoutData.iob.isEmpty {
                self.iobValue = currentNightscoutData.iob
            }
            if !currentNightscoutData.cob.isEmpty {
                self.cobValue = currentNightscoutData.cob
            }
            
            // Update Live Activity
            if #available(iOS 16.1, *) {
                 LiveActivityManager.shared.update(with: currentNightscoutData)
            }

            // Notify that data has been updated
            NotificationCenter.default.post(name: NSNotification.Name("NightscoutDataUpdated"), object: nil)
        }
    }
    #endif

    fileprivate func calculateColors(nightscoutData: NightscoutData) {
        self.sgvColor = Color(UIColorChanger.getBgColor(UnitsConverter.mgdlToDisplayUnits(nightscoutData.sgv)))
        self.sgvDeltaColor = Color(UIColorChanger.getDeltaLabelColor(
            UnitsConverter.mgdlToDisplayUnits(nightscoutData.bgdelta)))
        self.arrowColor = Color(
            UIColorChanger.getDeltaLabelColor(
                UnitsConverter.mgdlToDisplayUnits(nightscoutData.bgdelta)))
        self.timeColor = Color(UIColorChanger.getTimeLabelColor(nightscoutData.time))
        self.uploaderBatteryColor = Color(UIColorChanger.getBatteryLabelColor(nightscoutData.battery))
    }

    fileprivate func loadCareData() {
        let sensorAge: Date = NightscoutCacheService.singleton.getSensorChangeTime()
        self.sensorAgeColor = sensorAge.determineColorDependingOn(
            hoursUntilWarning: UserDefaultsRepository.sensorAgeHoursUntilWarning.value,
            hoursUntilCritical: UserDefaultsRepository.sensorAgeHoursUntilCritical.value)
        self.sensorAgeString = sensorAge.convertToAge(prefix: "S ")

        let cannulaAge: Date = NightscoutCacheService.singleton.getCannulaChangeTime()
        self.cannulaAgeColor = cannulaAge.determineColorDependingOn(
            hoursUntilWarning: UserDefaultsRepository.cannulaAgeHoursUntilWarning.value,
            hoursUntilCritical: UserDefaultsRepository.cannulaAgeHoursUntilCritical.value)
        self.cannulaAgeString = cannulaAge.convertToAge(prefix: "C ")

        let batteryAge: Date = NightscoutCacheService.singleton.getPumpBatteryChangeTime()
        self.batteryAgeColor = batteryAge.determineColorDependingOn(
            hoursUntilWarning: UserDefaultsRepository.batteryAgeHoursUntilWarning.value,
            hoursUntilCritical: UserDefaultsRepository.batteryAgeHoursUntilCritical.value)
        self.batteryAgeString = batteryAge.convertToAge(prefix: "B ")
    }

    fileprivate func loadDeviceStatusData() {
        let deviceStatusData = NightscoutCacheService.singleton.getDeviceStatusData({ [unowned self] result in
            self.extractDeviceStatusData(deviceStatusData: result)
        })

        self.extractDeviceStatusData(deviceStatusData: deviceStatusData)
    }

    fileprivate func extractDeviceStatusData(deviceStatusData: DeviceStatusData) {
        #if os(watchOS)
        self.reservoir = "R \(String(describing: deviceStatusData.reservoirUnits))"
        let profilePrefixCount = 4
        let profilePostfixCount = 6
        #else
        self.reservoir = "R \(String(describing: deviceStatusData.reservoirUnits))"
        self.reservoirValue = "R \(deviceStatusData.reservoirUnits)U"
        let profilePrefixCount = 7
        let profilePostfixCount = 7
        #endif

        self.reservoirColor = UIColorChanger.getReservoirColor(deviceStatusData.reservoirUnits)
        self.activeProfile = deviceStatusData.activePumpProfile.trimInfix(keepPrefixCharacterCount: profilePrefixCount, keepPostfixCharacterCount: profilePostfixCount)

        if deviceStatusData.temporaryBasalRate != "" &&
            deviceStatusData.temporaryBasalRateActiveUntil.remainingMinutes() > 0 {

            self.temporaryBasal = "TB \(deviceStatusData.temporaryBasalRate)% \(deviceStatusData.temporaryBasalRateActiveUntil.remainingMinutes())m"
        } else {
            self.temporaryBasal = "TB --"
        }

        NightscoutCacheService.singleton.getTemporaryTargetData() { temporaryTargetData in
            if temporaryTargetData.activeUntilDate.remainingMinutes() > 0 {
                #if os(watchOS)
                self.temporaryTarget = "TT \(UnitsConverter.mgdlToDisplayUnits(String(describing: temporaryTargetData.targetTop))) \(temporaryTargetData.activeUntilDate.remainingMinutes())m"
                #else
                self.temporaryTarget = "TT \(UnitsConverter.mgdlToDisplayUnits("\(temporaryTargetData.targetTop)")) \(temporaryTargetData.activeUntilDate.remainingMinutes())m"
                #endif
            } else {
                self.temporaryTarget = "TT --"
            }
        }
    }



    func loadChartData(forceRepaint: Bool, moveToLatestValue: Bool) {
        // show a message if the today & yesterday data is missing, we're gonna load them now (will show on first install and when URI changes)
        if UserDefaultsRepository.baseUri.exists && NightscoutCacheService.singleton.isEmpty && NightscoutDataRepository.singleton.isEmpty {
            // TODO: Show loading message
        }

        let newCachedTodaysBgValues: [BloodSugar]
        if NightscoutCacheService.singleton.hasTodaysBgDataPendingRequests {
            newCachedTodaysBgValues = NightscoutDataRepository.singleton.loadTodaysBgData()
        } else {
            newCachedTodaysBgValues = NightscoutCacheService.singleton.loadTodaysData { [unowned self] result in
                guard let result = result else { return }

                dispatchOnMain { [unowned self] in
                    if case .data(let newTodaysData) = result {
                        self.cachedTodaysBgValues = newTodaysData
                        paintChartData(todaysData: cachedTodaysBgValues, yesterdaysData: cachedYesterdaysBgValues, moveToLatestValue: true)
                        #if os(iOS)
                        evaluateAlarmActivationState()
                        #endif
                    }
                }
            }
        }
        cachedTodaysBgValues = newCachedTodaysBgValues

        let newCachedYesterdaysBgValues: [BloodSugar]
        if NightscoutCacheService.singleton.hasYesterdaysBgDataPendingRequests {
            newCachedYesterdaysBgValues = NightscoutDataRepository.singleton.loadYesterdaysBgData()
        } else {
            newCachedYesterdaysBgValues = NightscoutCacheService.singleton.loadYesterdaysData { [unowned self] result in
                guard let result = result else { return }

                dispatchOnMain { [unowned self] in
                    if case .data(let newYesterdaysData) = result {
                        self.cachedYesterdaysBgValues = newYesterdaysData
                        paintChartData(todaysData: cachedTodaysBgValues, yesterdaysData: cachedYesterdaysBgValues, moveToLatestValue: true)
                        #if os(iOS)
                        evaluateAlarmActivationState()
                        #endif
                    }
                }
            }
        }

        cachedYesterdaysBgValues = newCachedYesterdaysBgValues
        if forceRepaint {
            paintChartData(todaysData: cachedTodaysBgValues, yesterdaysData: cachedYesterdaysBgValues, moveToLatestValue: moveToLatestValue)
        }
    }

    fileprivate func paintChartData(todaysData: [BloodSugar], yesterdaysData: [BloodSugar], moveToLatestValue: Bool) {
        let todaysDataWithPrediction = todaysData + PredictionService.singleton.nextHourGapped

        #if os(watchOS)
        let device = WKInterfaceDevice.current()
        let bounds = device.screenBounds
        let canvasWidth = bounds.width * 6

        // Auto-follow on watchOS is governed by the interaction timeout, so a
        // repaint cannot unexpectedly override a recent Crown interaction.
        _ = moveToLatestValue
        skScene.paintChart(
            [todaysDataWithPrediction, yesterdaysData],
            newCanvasWidth: canvasWidth,
            maxYDisplayValue: CGFloat(UserDefaultsRepository.maximumBloodGlucoseDisplayed.value),
            moveToLatestValue: false,
            displayDaysLegend: false,
            useConstrastfulColors: false,
            showYesterdaysBgs: UserDefaultsRepository.showYesterdaysBgs.value)
        chartDidRepaint()
        #else
        _ = moveToLatestValue
        skScene.paintChart(
            [todaysDataWithPrediction, yesterdaysData],
            newCanvasWidth: CGFloat(2048),
            maxYDisplayValue: CGFloat(UserDefaultsRepository.maximumBloodGlucoseDisplayed.value),
            moveToLatestValue: false,
            useContrastfulColors: false,
            showYesterdaysBgs: UserDefaultsRepository.showYesterdaysBgs.value)
        chartDidRepaint()
        #endif
    }

    func repaintChartWithCurrentData() {
        paintChartData(todaysData: cachedTodaysBgValues, yesterdaysData: cachedYesterdaysBgValues, moveToLatestValue: true)
    }
}
