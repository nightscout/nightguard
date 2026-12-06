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
        handleConnect(interfaceController: interfaceController)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        handleConnect(interfaceController: interfaceController)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnect interfaceController: CPInterfaceController, from window: CPWindow) {
        handleDisconnect()
    }
    
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        handleDisconnect()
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
        let nightscoutData = NightscoutCacheService.singleton.getCurrentNightscoutData()
        
        let units = UserDefaultsRepository.units.value
        let bgValue = UnitsConverter.mgdlToDisplayUnits(nightscoutData.sgv, units: units)
            .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        let arrow = nightscoutData.bgdeltaArrow
        let delta = UnitsConverter.mgdlToDisplayUnitsWithSign(String(nightscoutData.bgdelta), units: units)
            .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
        let trend = "\(arrow)  \(delta) \(units)"
        var detail = trend
        if nightscoutData.time.doubleValue > 0 {
            let readingDate = Date(timeIntervalSince1970: nightscoutData.time.doubleValue / 1000)
            detail += "  ·  \(readingDate.formatted(date: .omitted, time: .shortened))"
        }
        let bgItem = CPListItem(text: "\(bgValue) \(units)", detailText: detail)
        bgItem.setAccessoryImage(makeHistoryImage(currentData: nightscoutData, units: units))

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

        let section = CPListSection(items: [bgItem, snoozeItem])
        return CPListTemplate(title: "Nightguard", sections: [section])
    }

    private func makeHistoryImage(currentData: NightscoutData, units: Units) -> UIImage? {
        let cache = NightscoutCacheService.singleton
        let now = Date().timeIntervalSince1970 * 1000
        let duration = NightguardDisplaySnapshot.liveActivityHistoryDuration * 1000
        let start = now - duration
        let history = NightguardDisplaySnapshot.historyValues(
            // The comparison series shifts yesterday's timestamps into today.
            cache.getYesterdaysBgDataRaw() + cache.getTodaysBgData(),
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
            return nil
        }

        let accessorySize = CPListItem.maximumImageSize
        // CarPlay scales wide accessory images to fit the trailing slot.
        let size = CGSize(width: accessorySize.width * 2.25, height: accessorySize.height)
        let traits = interfaceController?.carTraitCollection ?? UITraitCollection()
        let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        let labelStyle: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.label.resolvedColor(with: traits)
        ]
        let bounds = minimum == maximum ? [minimum] : [maximum, minimum]
        let labels = bounds.map {
            UnitsConverter.mgdlToDisplayUnits(String($0), units: units)
                .replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".") as NSString
        }
        let labelWidth = labels.map { $0.size(withAttributes: labelStyle).width }.max() ?? 0
        let plot = CGRect(origin: .zero, size: size).inset(by: UIEdgeInsets(
            top: 2, left: labelWidth + 6, bottom: 2, right: 2
        ))
        guard plot.width > 0, plot.height > 0 else { return nil }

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
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            for (bound, label) in zip(bounds, labels) {
                let x = labelWidth - label.size(withAttributes: labelStyle).width
                let centeredY = yPosition(bound) - font.lineHeight / 2
                let y = min(max(centeredY, 0), max(0, size.height - font.lineHeight))
                label.draw(at: CGPoint(x: x, y: y), withAttributes: labelStyle)
            }

            cg.setStrokeColor(color.cgColor)
            cg.setFillColor(color.cgColor)
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            var previous: (point: CGPoint, timestamp: Double)?
            for sample in samples {
                let point = CGPoint(
                    x: plot.minX + plot.width * (sample.timestamp - start) / duration,
                    y: yPosition(sample.value)
                )
                if let previous, sample.timestamp - previous.timestamp < 16 * 60 * 1000 {
                    cg.move(to: previous.point)
                    cg.addLine(to: point)
                    cg.strokePath()
                }
                cg.fillEllipse(in: CGRect(x: point.x - 1.5, y: point.y - 1.5, width: 3, height: 3))
                previous = (point, sample.timestamp)
            }
        }

        image.accessibilityLabel = NSLocalizedString("Last hour", comment: "CarPlay glucose chart time window")
        return image.withRenderingMode(.alwaysOriginal)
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
        NotificationCenter.default.addObserver(self, selector: #selector(updateCarPlayUI), name: NSNotification.Name("ProAccessStatusChanged"), object: nil)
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
        snoozeObservation = nil
        snoozeExpiration?.cancel()
        snoozeExpiration = nil
        self.interfaceController = nil
        NotificationCenter.default.removeObserver(self)
    }
}
