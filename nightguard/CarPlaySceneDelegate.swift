//
//  CarPlaySceneDelegate.swift
//  nightguard
//

import CarPlay
import UIKit

class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    
    var interfaceController: CPInterfaceController?
    private var snoozeObservation: ObservationToken?
    private var snoozeExpiration: DispatchWorkItem?
    
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        active = templateApplicationScene.activationState == .foregroundActive
        handleConnect(interfaceController: interfaceController)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        active = templateApplicationScene.activationState == .foregroundActive
        handleConnect(interfaceController: interfaceController)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnect interfaceController: CPInterfaceController, from window: CPWindow) {
        handleDisconnect()
    }
    
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        handleDisconnect()
    }

    private var refreshTimer: Timer?
    private var latestReading: NightscoutData?
    private var active = false

    func sceneDidBecomeActive(_ scene: UIScene) {
        active = true
        reconcileRefresh()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        active = false
        stopRefresh()
    }

    private func stopRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    @objc private func reconcileRefresh() {
        guard active, interfaceController != nil, PurchaseManager.shared.hasProFeatureAccess else {
            stopRefresh()
            latestReading = nil
            updateCarPlayUI()
            return
        }
        guard refreshTimer == nil else { return }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.poll(force: false)
        }
        poll(force: true)
    }

    private func currentReading() -> CarPlayReading {
        CarPlayReading(stored: NightscoutDataRepository.singleton.loadCurrentNightscoutData(),
                       fetched: latestReading)
    }

    private func poll(force: Bool) {
        guard let timer = refreshTimer else { return }
        refreshTemplate()
        guard !UserDefaultsRepository.baseUri.value.isEmpty,
              force || currentReading().needsRefresh(everyMinute: UserDefaultsRepository.checkBGEveryMinute.value) else { return }

        // Bypass the five-minute stream cache only when due. Concurrent callers
        // still share the network request, including the phone's foreground UI.
        AppLogger.singleton.debug("CarPlay: requesting glucose entries")
        NightscoutEntriesStream.shared.refresh(force: true) { [weak self, weak timer] result in
            guard let self, let timer, timer === self.refreshTimer else { return }
            guard case .data(let records) = result else {
                AppLogger.singleton.warning("CarPlay: entry refresh failed")
                return
            }
            NightscoutService.singleton.makeCurrentData(from: records, enrichWithProperties: false) { [weak self, weak timer] result in
                guard let self, let timer, timer === self.refreshTimer else { return }
                guard case .data(let reading) = result else {
                    AppLogger.singleton.warning("CarPlay: no glucose reading available")
                    return
                }
                // Keep the lightweight result local to avoid overwriting pump
                // properties or interfering with the phone's alarm evaluation.
                self.latestReading = CarPlayReading(stored: reading, fetched: self.latestReading).data
                self.refreshTemplate()
            }
        }
    }

    @objc private func updateCarPlayUI() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshTemplate()
        }
    }

    private func refreshTemplate() {
        #if MAIN_APP
        AppLogger.singleton.debug("CarPlay: updateCarPlayUI")
        #endif
        guard let interfaceController = interfaceController else {
            #if MAIN_APP
            AppLogger.singleton.warning("CarPlay: interfaceController is nil in updateCarPlayUI")
            #endif
            return
        }
        scheduleSnoozeRefresh()
        let template = createRootTemplate()
        if let current = interfaceController.rootTemplate as? CPListTemplate,
           let updated = template as? CPListTemplate {
            current.updateSections(updated.sections)
            return
        }
        interfaceController.setRootTemplate(template, animated: false) { success, error in
            #if MAIN_APP
            AppLogger.singleton.debug("CarPlay: update setRootTemplate success=\(success), error=\(String(describing: error))")
            #endif
        }
    }

    private func createRootTemplate() -> CPTemplate {
        if PurchaseManager.shared.hasProFeatureAccess {
            return createListTemplate()
        }
        return createProRequiredTemplate()
    }

    private func createListTemplate() -> CPListTemplate {
        let current = currentReading()
        let nightscoutData = current.data
        
        let units = UserDefaultsRepository.units.value
        let bgValue = UnitsConverter.mgdlToDisplayUnits(nightscoutData.sgv, units: units)
            .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        let arrow = nightscoutData.bgdeltaArrow
        let delta = UnitsConverter.mgdlToDisplayUnitsWithSign(String(nightscoutData.bgdelta), units: units)
            .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        var detail = "\(arrow) \(delta)"
        if nightscoutData.time.doubleValue > 0 {
            let readingDate = Date(timeIntervalSince1970: nightscoutData.time.doubleValue / 1000)
            detail += " · \(readingDate.formatted(date: .omitted, time: .shortened))"
        }
        if current.isStale {
            detail = NSLocalizedString("Stale reading", comment: "CarPlay glucose older than 15 minutes") + " · " + detail
        }
        let reading = "\(bgValue) \(units)"
        let readingItem = CPListItem(text: reading, detailText: detail)
        var items: [CPListTemplateItem] = [readingItem]
        if #available(iOS 26.0, *) {
            let images = historyImages(currentData: nightscoutData, units: units,
                                       size: CPListImageRowItemRowElement.maximumImageSize, count: 3)
            if !images.isEmpty {
                let elements = images.map { CPListImageRowItemRowElement(image: $0, title: nil, subtitle: nil) }
                items.append(CPListImageRowItem(text: nil, elements: elements, allowsMultipleLines: false))
            }
        } else {
            let height = CPListItem.maximumImageSize.height
            let size = CGSize(width: height * 2.25, height: height)
            readingItem.setAccessoryImage(historyImages(currentData: nightscoutData, units: units,
                                                        size: size, count: 1).first)
        }

        let remainingMinutes = AlarmRule.getRemainingSnoozeMinutes()
        let snoozeItem = CPListItem(
            text: remainingMinutes > 0
                ? NSLocalizedString("Stop Snoozing", comment: "Stop Snoozing button")
                : NSLocalizedString("Snooze 30m", comment: ""),
            detailText: remainingMinutes > 0
                ? String(format: NSLocalizedString("Snoozed for %dmin", comment: ""), remainingMinutes)
                : NSLocalizedString("Snooze all alarms for 30 minutes", comment: "")
        )
        snoozeItem.setImage(UIImage(systemName: remainingMinutes > 0 ? "bell" : "zzz"))
        snoozeItem.handler = { _, completion in
            if AlarmRule.isSnoozed(ignoreTransientLocalAudioSuppression: true) {
                AlarmRule.disableSnooze()
            } else {
                AlarmRule.snooze(30)
                AlarmSound.stop()
            }
            completion()
        }

        items.append(snoozeItem)
        let section = CPListSection(items: items)
        return CPListTemplate(title: "Nightguard", sections: [section])
    }

    private func historyImages(currentData: NightscoutData, units: Units, size: CGSize, count: Int) -> [UIImage] {
        let repository = NightscoutDataRepository.singleton
        let now = Date().timeIntervalSince1970 * 1000
        let duration = NightguardDisplaySnapshot.liveActivityHistoryDuration * 1000
        let start = now - duration
        let history = NightguardDisplaySnapshot.historyValues(
            // The comparison series shifts yesterday's timestamps into today.
            repository.loadYesterdaysBgDataRaw() + repository.loadTodaysBgData()
                + NightscoutEntriesStream.shared.bloodSugars(
                    from: Date(timeIntervalSince1970: start / 1000), to: Date()
                ),
            including: currentData
        )
        var samplesByTimestamp: [Double: BloodSugar] = [:]
        for sample in history where sample.isValid && sample.value.isFinite &&
            !sample.isMeteredBloodGlucoseValue && sample.timestamp >= start && sample.timestamp <= now {
            samplesByTimestamp[sample.timestamp] = sample
        }
        let samples = samplesByTimestamp.values.sorted { $0.timestamp < $1.timestamp }
        guard let minimum = samples.map(\.value).min(),
              let maximum = samples.map(\.value).max(),
              samples.first?.timestamp != samples.last?.timestamp else {
            return []
        }

        let tiled = count > 1
        let scale = size.height / (tiled ? 72 : 48)
        let padding = 2 * scale
        let traits = interfaceController?.carTraitCollection ?? UITraitCollection()
        let font = UIFont.monospacedDigitSystemFont(ofSize: 10 * scale, weight: .medium)
        let labelStyle: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.label.resolvedColor(with: traits)
        ]
        let bounds = minimum == maximum ? [minimum] : [maximum, minimum]
        func displayValue(_ value: Float) -> String {
            UnitsConverter.mgdlToDisplayUnits(String(value), units: units)
                .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        }
        let labels = bounds.map { displayValue($0) as NSString }
        let labelWidth = labels.map { $0.size(withAttributes: labelStyle).width }.max() ?? 0
        // Clip a single continuous plot into equal time windows, including lines
        // crossing a boundary. Keep labels outside the curve on square tiles.
        let margin = tiled ? font.lineHeight + padding : padding
        let plot = CGRect(x: tiled ? 0 : labelWidth + 3 * padding, y: margin,
                          width: tiled ? size.width : size.width - labelWidth - 4 * padding,
                          height: size.height - 2 * margin)
        guard plot.width > 0, plot.height > 0 else { return [] }

        let lower = minimum == maximum ? minimum - 1 : minimum
        let upper = minimum == maximum ? maximum + 1 : maximum
        func yPosition(_ value: Float) -> CGFloat {
            let clamped = min(max(value, lower), upper)
            return plot.maxY - plot.height * CGFloat((clamped - lower) / (upper - lower))
        }
        let color = UIColorChanger.getBgColorFromMgdl(currentData.sgv)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, interfaceController?.carTraitCollection.displayScale ?? 1)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let interval = duration / Double(count)
        return (0..<count).map { index in
            let windowStart = start + Double(index) * interval
            let time = Date(timeIntervalSince1970: windowStart / 1000).formatted(date: .omitted, time: .shortened)
            let windowEnd = start + Double(index + 1) * interval
            let values = samples.filter {
                $0.timestamp >= windowStart && (index == count - 1 || $0.timestamp < windowEnd)
            }.map(\.value)
            let rangeText: String
            if let low = values.min(), let high = values.max() {
                let from = displayValue(low)
                let to = displayValue(high)
                rangeText = from == to ? from : "\(from)–\(to)"
            } else {
                rangeText = "—"
            }
            let image = renderer.image { context in
                let cg = context.cgContext
                if tiled {
                    let range = rangeText as NSString
                    let width = range.size(withAttributes: labelStyle).width
                    range.draw(at: CGPoint(x: (size.width - width) / 2, y: 0), withAttributes: labelStyle)
                    let caption = time as NSString
                    let x = (size.width - caption.size(withAttributes: labelStyle).width) / 2
                    caption.draw(at: CGPoint(x: x, y: size.height - font.lineHeight), withAttributes: labelStyle)
                    cg.setStrokeColor(UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.25).cgColor)
                    cg.setLineWidth(scale / 2)
                    for bound in bounds {
                        let y = yPosition(bound)
                        cg.move(to: CGPoint(x: 0, y: y))
                        cg.addLine(to: CGPoint(x: size.width, y: y))
                        cg.strokePath()
                    }
                }
                if !tiled {
                    for (bound, label) in zip(bounds, labels) {
                        let x = padding + labelWidth - label.size(withAttributes: labelStyle).width
                        let centeredY = yPosition(bound) - font.lineHeight / 2
                        let y = min(max(centeredY, 0), size.height - font.lineHeight)
                        label.draw(at: CGPoint(x: x, y: y), withAttributes: labelStyle)
                    }
                }

                cg.setStrokeColor(color.cgColor)
                cg.setFillColor(color.cgColor)
                let radius = 1.5 * scale
                cg.setLineWidth(radius)
                cg.setLineCap(.round)
                var previous: (point: CGPoint, timestamp: Double)?
                for sample in samples {
                    let point = CGPoint(
                        x: plot.minX + plot.width * (sample.timestamp - windowStart) / interval,
                        y: yPosition(sample.value)
                    )
                    if let previous, sample.timestamp - previous.timestamp < 16 * 60 * 1000 {
                        cg.move(to: previous.point)
                        cg.addLine(to: point)
                        cg.strokePath()
                    }
                    cg.fillEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
                    previous = (point, sample.timestamp)
                }
            }

            let result = image.withRenderingMode(.alwaysOriginal)
            result.accessibilityLabel = tiled ? "\(time), \(rangeText)" : NSLocalizedString("Last hour", comment: "CarPlay glucose chart time window")
            return result
        }
    }

    private func createProRequiredTemplate() -> CPListTemplate {
        let title = NSLocalizedString("Pro required", comment: "CarPlay Pro required title")
        let detail = NSLocalizedString("CarPlay is available with a Pro subscription.", comment: "CarPlay Pro required detail")
        let item = CPListItem(text: title, detailText: detail)
        let section = CPListSection(items: [item])
        let template = CPListTemplate(title: "Nightguard", sections: [section])
        return template
    }

    private func handleConnect(interfaceController: CPInterfaceController) {
        #if MAIN_APP
        AppLogger.singleton.debug("CarPlay: didConnect")
        #endif
        if self.interfaceController != nil { handleDisconnect() }
        self.interfaceController = interfaceController
        snoozeObservation = AlarmRule.snoozedUntilTimestamp.observeChanges { [weak self] _ in
            self?.updateCarPlayUI()
        }
        scheduleSnoozeRefresh()

        let template = createRootTemplate()
        interfaceController.setRootTemplate(template, animated: true) { success, error in
            #if MAIN_APP
            AppLogger.singleton.debug("CarPlay: setRootTemplate success=\(success), error=\(String(describing: error))")
            #endif
        }

        NotificationCenter.default.addObserver(self, selector: #selector(updateCarPlayUI), name: NSNotification.Name("NightscoutDataUpdated"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reconcileRefresh), name: NSNotification.Name("ProAccessStatusChanged"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(updateCarPlayUI), name: Notification.Name("CarPlayBackgroundDataUpdated"), object: nil)
        if active { reconcileRefresh() }
    }

    private func scheduleSnoozeRefresh() {
        snoozeExpiration?.cancel()
        snoozeExpiration = nil
        let remaining = AlarmRule.getSnoozedUntilTimestamp() - Date().timeIntervalSince1970
        guard remaining > 0 else { return }

        let nextMinute = remaining - (ceil(remaining / 60) - 1) * 60
        let refresh = DispatchWorkItem { [weak self] in
            self?.refreshTemplate()
        }
        snoozeExpiration = refresh
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, nextMinute), execute: refresh)
    }

    private func handleDisconnect() {
        stopRefresh()
        latestReading = nil
        snoozeObservation = nil
        snoozeExpiration?.cancel()
        snoozeExpiration = nil
        self.interfaceController = nil
        NotificationCenter.default.removeObserver(self)
    }
}
