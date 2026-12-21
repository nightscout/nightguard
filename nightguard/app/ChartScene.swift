//
//  ChartScene.swift
//  nightguard
//
//  Created by Dirk Hermanns on 28.02.17.
//  Copyright © 2017 private. All rights reserved.
//

import Foundation
import SpriteKit

class ChartScene : SKScene {
    
    var chartNode = SKSpriteNode()
    var lastXTranslation : CGFloat = 0
    var canvasWidth : CGFloat = 0
    // Maximum right position of the chart
    var maxXPosition : CGFloat = 0
    // Minimum (left) position of the chart
    var minXPosition : CGFloat = 0
    var oldBloodSugarDays : [[BloodSugar]] = []
    // the maximum blood glucose value that will be displayed in the chart
    var maxYDisplayValue : CGFloat = 350
    var showYesterdaysBgs : Bool = true
    private(set) var latestXPosition: CGFloat?

    private let moveToLatestActionKey = "moveToLatestValue"

    // MARK: - Chart selection
    private let selectionTimeout: TimeInterval = 5
    private let treatmentSelectionTolerance: Double = 5 * 60 * 1000
    private var chartPainter: ChartPainter?
    private var selectionTimeoutWorkItem: DispatchWorkItem?
    private var selectionOverlay = SKNode()
    private(set) var isSelecting = false
    private(set) var selectedBloodSugar: BloodSugar?
    private(set) var selectedTreatments: [Treatment] = []
    private var crownSelectionActive = false
    
    init(size: CGSize, newCanvasWidth : CGFloat, useContrastfulColors : Bool, showYesterdaysBgs : Bool) {
        
        super.init(size: size)

        self.size = size
        self.backgroundColor = UIColor.black
        self.showYesterdaysBgs = showYesterdaysBgs

        initialPlacingOfChart()
        
        paintChart([[], []], newCanvasWidth: newCanvasWidth, maxYDisplayValue: 350, moveToLatestValue: false, useContrastfulColors: useContrastfulColors, showYesterdaysBgs: showYesterdaysBgs)
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // maxYDisplayValue is the maximum Value that will be displayed in the chart.
    // Blood values that are higher will be set to maxYDisplayValue instead.
    #if os(iOS)
    @discardableResult
    func resizeChart(to viewport: CGSize) -> Bool {
        guard viewport.width.isFinite, viewport.height.isFinite,
              viewport.width > 0, viewport.height >= 1, viewport != size else { return false }

        let oldSize = size
        size = viewport
        AppLogger.singleton.debug("ChartScene: layout view=\(viewport) previous=\(oldSize) scene=\(size)")
        paintChart(oldBloodSugarDays, newCanvasWidth: canvasWidth, maxYDisplayValue: maxYDisplayValue,
                   moveToLatestValue: false, useContrastfulColors: false, showYesterdaysBgs: showYesterdaysBgs)
        chartNode.position.x = normalizedXPosition(chartNode.position.x)
        return true
    }
    #endif

    func paintChart(_ days : [[BloodSugar]], newCanvasWidth : CGFloat, maxYDisplayValue : CGFloat, moveToLatestValue : Bool,
                    displayDaysLegend : Bool, useConstrastfulColors : Bool, showYesterdaysBgs : Bool) {

        let anchor = selectedBloodSugar.flatMap { value in
            self.chartPainter.map { (value.timestamp, screenX(for: value, painter: $0)) }
        }
        if !crownSelectionActive { deactivateSelection() }
        
        self.oldBloodSugarDays = days
        self.maxYDisplayValue = maxYDisplayValue
        self.canvasWidth = newCanvasWidth
        self.maxXPosition = 0
        self.minXPosition = size.width - canvasWidth

        AppLogger.singleton.debug(
            "ChartScene: paint requested days=\(days.count) valueCounts=\(days.map(\.count)) scene=\(size.width)x\(size.height) canvasWidth=\(canvasWidth)",
            category: .nightscout
        )
        
        let chartPainter : ChartPainter = ChartPainter(
            canvasWidth: Int(canvasWidth),
            canvasHeight: Int(size.height))

        let (chartImage, displayPosition) = chartPainter.drawImage(
            days, maxBgValue: maxYDisplayValue,
            upperBoundNiceValue: UserDefaultsRepository.upperBound.value,
            lowerBoundNiceValue: UserDefaultsRepository.lowerBound.value,
            displayDaysLegend: displayDaysLegend,
            showYesterdaysBGValues: showYesterdaysBgs,
            useContrastfulColors: useConstrastfulColors
        )
        
        // do nothing if the chart couldn't be created
        if chartImage == nil
            || ((chartImage?.size.width ?? 0) <= CGFloat(0))
            || ((chartImage?.size.height ?? 0) <= CGFloat(0)) {
            AppLogger.singleton.error(
                "ChartScene: ChartPainter returned no drawable image valueCounts=\(days.map(\.count)) scene=\(size.width)x\(size.height)",
                category: .nightscout
            )
            return
        }

        let hasDrawableInput = days.count != 1 && days.contains { $0.count > 1 }
        if hasDrawableInput && chartImage?.size == CGSize(width: 10, height: 10) {
            AppLogger.singleton.warning(
                "ChartScene: ChartPainter returned its empty placeholder image valueCounts=\(days.map(\.count))",
                category: .nightscout
            )
        }

        self.chartPainter = chartPainter
        // Clear any existing actions before applying new texture. The caller
        // can immediately re-apply the auto-follow policy after this repaint.
        self.chartNode.removeAllActions()

        let chartTexture = SKTexture(image: chartImage!)
        self.chartNode.texture = chartTexture  // Set directly instead of using action
        self.chartNode.size = chartImage!.size
        self.chartNode.zPosition = 1
        
        // Keep the latest target independent of the repaint. This lets the
        // watch return to the newest value after an inactivity timeout without
        // drawing the entire chart again.
        if displayPosition > 0 {
            latestXPosition = normalizedXPosition(-CGFloat(displayPosition) + CGFloat(size.width))
        } else {
            latestXPosition = nil
        }

        if crownSelectionActive {
            // The time scale can change when a new reading arrives.
            if let (timestamp, x) = anchor,
               let value = selectableBloodSugars.min(by: {
                   abs($0.timestamp - timestamp) < abs($1.timestamp - timestamp)
               }) {
                moveXTranslationPosition(x - screenX(for: value, painter: chartPainter))
                updateSelection(value)
            } else {
                beginCrownSelection()
            }
        } else if moveToLatestValue {
            self.moveToLatestValue(animated: true)
        }
    }

    func moveToLatestValue(animated: Bool = true) {
        guard let latestXPosition else { return }

        chartNode.removeAction(forKey: moveToLatestActionKey)
        guard animated else {
            chartNode.position = CGPoint(x: latestXPosition, y: 0)
            return
        }

        let action = SKAction.move(
            to: CGPoint(x: latestXPosition, y: 0),
            duration: 1)
        chartNode.run(action, withKey: moveToLatestActionKey)
    }

    func stopMovingToLatestValue() {
        chartNode.removeAction(forKey: moveToLatestActionKey)
    }
        
    // maxYDisplayValue is the maximum Value that will be displayed in the chart.
    // Blood values that are higher will be set to maxYDisplayValue instead.
    func paintChart(_ days : [[BloodSugar]], newCanvasWidth : CGFloat, maxYDisplayValue : CGFloat, moveToLatestValue : Bool, useContrastfulColors : Bool, showYesterdaysBgs: Bool) {

        
        paintChart(days, newCanvasWidth: newCanvasWidth, maxYDisplayValue: maxYDisplayValue, moveToLatestValue: moveToLatestValue, displayDaysLegend: true, useConstrastfulColors: useContrastfulColors, showYesterdaysBgs: showYesterdaysBgs)
    }
    
    fileprivate func initialPlacingOfChart() {

        self.chartNode.anchorPoint = CGPoint(x: 0, y: 0)
        self.chartNode.position = CGPoint(x: 0, y: 0)

        self.removeAllChildren()
        self.insertChild(self.chartNode, at: 0)
        self.chartNode.zPosition = -1
        selectionOverlay.zPosition = 100
        self.addChild(selectionOverlay)
    }

    func reinitializeChart() {
        // Recreate the chartNode to fix any texture corruption
        self.chartNode.removeFromParent()
        self.chartNode = SKSpriteNode()
        initialPlacingOfChart()
    }

    // MARK: - Chart selection

    /// Toggles the iPhone selection mode. The x coordinate is in scene coordinates.
    func toggleSelection(atSceneX sceneX: CGFloat) {
        if isSelecting {
            deactivateSelection()
        } else {
            activateSelection(atSceneX: sceneX)
        }
    }

    /// Starts selection at the nearest glucose value to the supplied scene x coordinate.
    func activateSelection(atSceneX sceneX: CGFloat? = nil) {
        guard let painter = chartPainter else { return }
        let values = selectableBloodSugars
        guard !values.isEmpty else { return }

        let selected: BloodSugar
        if let sceneX {
            selected = values.min { lhs, rhs in
                abs(screenX(for: lhs, painter: painter) - sceneX) < abs(screenX(for: rhs, painter: painter) - sceneX)
            } ?? values[0]
        } else {
            selected = values.last ?? values[0]
        }

        isSelecting = true
        selectedBloodSugar = selected
        selectedTreatments = treatments(for: selected)
        redrawSelectionOverlay()
        selectionOverlay.alpha = 0
        selectionOverlay.run(.fadeIn(withDuration: 0.14), withKey: "appear")
        restartSelectionTimeout()
    }

    func beginCrownSelection() {
        stopMovingToLatestValue()
        deactivateSelection()
        crownSelectionActive = true
        activateSelection(atSceneX: size.width / 2)
    }

    func deactivateSelection() {
        crownSelectionActive = false
        selectionTimeoutWorkItem?.cancel()
        selectionTimeoutWorkItem = nil
        isSelecting = false
        selectedBloodSugar = nil
        selectedTreatments = []
        selectionOverlay.removeAllChildren()
    }

    /// Selects the nearest value while the user drags across the chart.
    func moveSelection(toSceneX sceneX: CGFloat) {
        guard isSelecting, let painter = chartPainter else { return }
        guard let selected = selectableBloodSugars.min(by: {
            abs(screenX(for: $0, painter: painter) - sceneX) < abs(screenX(for: $1, painter: painter) - sceneX)
        }) else { return }

        updateSelection(selected)
    }

    /// Moves one or more entries in the selection list. This is used by the Digital Crown.
    func moveSelection(by steps: Int) {
        let values = selectableBloodSugars
        guard !values.isEmpty else { return }

        if !isSelecting {
            beginCrownSelection()
            return
        }

        guard let current = selectedBloodSugar,
              let currentIndex = values.firstIndex(where: { $0.timestamp == current.timestamp && $0.value == current.value }) else {
            beginCrownSelection()
            return
        }

        let targetIndex = min(max(currentIndex + steps, 0), values.count - 1)
        let target = values[targetIndex]
        if let painter = chartPainter {
            let x = screenX(for: target, painter: painter)
            let inset = size.width * 0.2
            let visibleX = min(max(x, inset), size.width - inset)
            moveXTranslationPosition(visibleX - x)
        }
        updateSelection(target)
    }

    private var selectableBloodSugars: [BloodSugar] {
        // The previous-day overlay remains visible, but is never selectable.
        oldBloodSugarDays.first?.filter { value in
            value.isValid && value.date <= Date()
        } ?? []
    }

    private func updateSelection(_ value: BloodSugar) {
        selectedBloodSugar = value
        selectedTreatments = treatments(for: value)
        redrawSelectionOverlay()
        restartSelectionTimeout()
    }

    private func restartSelectionTimeout() {
        // The watch model owns the Crown timeout so it can pause offscreen.
        guard !crownSelectionActive else { return }
        selectionTimeoutWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.deactivateSelection()
        }
        selectionTimeoutWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + selectionTimeout, execute: workItem)
    }

    private func screenX(for value: BloodSugar, painter: ChartPainter) -> CGFloat {
        return chartNode.position.x + CGFloat(painter.stretchedXValue(value.timestamp))
    }

    private func treatments(for value: BloodSugar) -> [Treatment] {
        TreatmentsStream.singleton.treatments.filter {
            abs($0.timestamp - value.timestamp) <= treatmentSelectionTolerance
        }
    }

    private func redrawSelectionOverlay() {
        selectionOverlay.removeAllChildren()
        guard isSelecting,
              let value = selectedBloodSugar,
              let painter = chartPainter else { return }

        let x = screenX(for: value, painter: painter)
        // ChartPainter draws in a top-left coordinate system, while SpriteKit
        // positions overlay nodes in a bottom-left coordinate system.
        let y = size.height - painter.calcYValue(value.value)
        let compact = size.height <= 150 || size.width < 240
        let center = CGPoint(x: x, y: y)
        let vertical = SKShapeNode(rectOf: CGSize(width: 1, height: size.height))
        vertical.position = CGPoint(x: x, y: size.height / 2)
        vertical.fillColor = UIColor.white.withAlphaComponent(0.52)
        vertical.strokeColor = .clear
        selectionOverlay.addChild(vertical)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: y))
        path.addLine(to: CGPoint(x: size.width, y: y))
        let horizontal = SKShapeNode(path: path.copy(dashingWithPhase: 0, lengths: [4, 4]))
        horizontal.strokeColor = UIColor.white.withAlphaComponent(0.32)
        horizontal.lineWidth = 1
        selectionOverlay.addChild(horizontal)

        let halo = SKShapeNode(circleOfRadius: compact ? 8 : 12)
        halo.position = center
        halo.fillColor = UIColor.nightguardGreen().withAlphaComponent(0.24)
        halo.strokeColor = .clear
        halo.zPosition = 1
        selectionOverlay.addChild(halo)

        let point = SKShapeNode(circleOfRadius: compact ? 3.5 : 5)
        point.position = center
        point.fillColor = UIColor.nightguardGreen()
        point.strokeColor = .white
        point.lineWidth = compact ? 1 : 1.5
        point.zPosition = 2
        selectionOverlay.addChild(point)

        let card = selectionCard(for: value, compact: compact)
        let frame = Self.selectionCardFrame(at: center, cardSize: card.frame.size, in: size)
        card.setScale(frame.width / card.frame.width)
        card.position = CGPoint(x: frame.midX, y: frame.midY)
        card.zPosition = 4
        selectionOverlay.addChild(card)

        if !selectedTreatments.isEmpty {
            for treatment in selectedTreatments {
                let treatmentPoint = SKShapeNode(circleOfRadius: size.height < 400 ? 6 : 9)
                treatmentPoint.position = CGPoint(
                    x: chartNode.position.x + CGFloat(painter.stretchedXValue(treatment.timestamp)),
                    y: y)
                treatmentPoint.fillColor = .clear
                treatmentPoint.strokeColor = UIColor.nightguardYellow()
                treatmentPoint.lineWidth = compact ? 1 : 1.5
                treatmentPoint.zPosition = 3
                selectionOverlay.addChild(treatmentPoint)
            }
        }
    }

    private func selectionCard(for value: BloodSugar, compact: Bool) -> SKShapeNode {
        let padding: CGFloat = compact ? 5 : 9
        let gap: CGFloat = compact ? 2 : 4
        var rows: [SKLabelNode] = []
        func addRow(_ text: String, _ font: UIFont, _ color: UIColor) {
            let label = SKLabelNode()
            label.attributedText = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: color
            ])
            label.verticalAlignmentMode = .center
            rows.append(label)
        }

        addRow(UnitsConverter.mgdlToDisplayUnits(value.value.cleanValue),
               .monospacedDigitSystemFont(ofSize: compact ? 15 : 22, weight: .semibold), .white)
        addRow(selectionTimeFormatter.string(from: value.date),
               .systemFont(ofSize: compact ? 10 : 13), UIColor(white: 0.8, alpha: 1))
        let treatments = selectedTreatments.map(treatmentText).filter { !$0.isEmpty }
        if !treatments.isEmpty {
            addRow(treatments.joined(separator: "  "), .systemFont(ofSize: compact ? 11 : 14, weight: .medium),
                   .nightguardYellow())
            if let row = rows.last {
                let available = compact ? size.width / 2 - 14 : size.width - 10
                row.preferredMaxLayoutWidth = max(1, available - 2 * padding)
                row.numberOfLines = compact ? 2 : 3
                row.lineBreakMode = .byTruncatingTail
            }
        }

        let width = (rows.map { $0.frame.width }.max() ?? 0) + 2 * padding
        let height = rows.reduce(2 * padding - gap) { $0 + $1.frame.height + gap }
        let card = SKShapeNode(rectOf: CGSize(width: width, height: height), cornerRadius: compact ? 8 : 12)
        card.fillColor = UIColor(white: 0.10, alpha: 0.95)
        card.strokeColor = UIColor(white: 1, alpha: 0.2)
        card.lineWidth = 0.75
        var top = height / 2 - padding
        for row in rows {
            row.position.y = top - row.frame.height / 2
            row.zPosition = 1
            card.addChild(row)
            top -= row.frame.height + gap
        }
        return card
    }

    static func selectionCardFrame(at point: CGPoint, cardSize: CGSize, in size: CGSize) -> CGRect {
        let margin: CGFloat = 4
        let offset: CGFloat = size.height <= 150 ? 9 : 14
        // Fit on at least one side of the focus point, including on small watches.
        let horizontalRoom = max(point.x, size.width - point.x) - margin - offset
        let verticalRoom = max(point.y, size.height - point.y) - margin - offset
        let sideScale = max(horizontalRoom / cardSize.width, verticalRoom / cardSize.height)
        let scale = max(0, min(1, sideScale, (size.width - 2 * margin) / cardSize.width,
                               (size.height - 2 * margin) / cardSize.height))
        let fitted = CGSize(width: cardSize.width * scale, height: cardSize.height * scale)
        let x = point.x < size.width / 2 ? point.x + offset : point.x - offset - fitted.width
        let y = point.y < size.height / 2 ? point.y + offset : point.y - offset - fitted.height
        return CGRect(x: max(margin, min(x, size.width - margin - fitted.width)),
                      y: max(margin, min(y, size.height - margin - fitted.height)),
                      width: fitted.width, height: fitted.height)
    }

    private lazy var selectionTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()

    private func treatmentText(_ treatment: Treatment) -> String {
        if let meal = treatment as? MealBolusTreatment {
            return treatmentAmount(carbs: meal.carbs, insulin: meal.insulin)
        }
        if let correction = treatment as? CorrectionBolusTreatment {
            return String(format: NSLocalizedString("Bolus %.1fU", comment: "Selected correction bolus"), correction.insulin)
        }
        if let wizard = treatment as? BolusWizardTreatment {
            return String(format: NSLocalizedString("Bolus %.1fU", comment: "Selected bolus wizard treatment"), wizard.insulin)
        }
        if let carbs = treatment as? CarbCorrectionTreatment {
            return String(format: NSLocalizedString("Carbs %dg", comment: "Selected carb treatment"), carbs.carbs)
        }
        return ""
    }

    private func treatmentAmount(carbs: Int, insulin: Double) -> String {
        var result = carbs > 0 ? "\(carbs)g" : ""
        if insulin > 0 {
            if !result.isEmpty { result += "/" }
            result += String(format: "%.1fU", insulin)
        }
        return result
    }
    
    fileprivate func boundLayerPos(_ aNewPosition: CGPoint) -> CGPoint {
        let winSize = self.size
        var retval = aNewPosition
        retval.x = CGFloat(min(retval.x, 0))
        retval.x = CGFloat(max(retval.x, -(chartNode.size.width) + winSize.width))
        retval.y = self.position.y
        
        return retval
    }
    
    func stopSwipeAction() {
        chartNode.removeAllActions()
    }
    
    func draggedByATouch(_ xtranslation : CGFloat) {
        
        moveXTranslationPosition(xtranslation)
    }
    
    func swipeChart(_ x : CGFloat) {
        
        let newXPosition = chartNode.position.x + CGFloat(x)
        if isTooMuchLeft(newXPosition) {
            let modifiedXPosition = -canvasWidth + size.width - 25
            let reducedSwipeAction = SKAction.move(to: CGPoint(x: modifiedXPosition, y: 0), duration: min(1, abs(Double((chartNode.position.x + canvasWidth + size.width + 25) / x))))
            wooberBackToRight(chartNode, action: reducedSwipeAction)
        } else if isTooMuchRight(newXPosition) {
            let reducedSwipeAction = SKAction.move(to: CGPoint(x: 0+25, y: 0), duration: abs(Double(chartNode.position.x / x)))
            wooberBackToLeft(chartNode, action: reducedSwipeAction)
        } else {
            let swipeAction = SKAction.moveBy(x: x, y: 0, duration: 1)
            swipeAction.timingMode = SKActionTimingMode.easeOut
            chartNode.run(swipeAction, withKey: "swipe")
        }
    }
    
    func moveChart(_ x : Double) {
        
        moveXTranslationPosition(CGFloat(x))
    }
    
    // Called when the user pinches the display. Used to scale the maximum blood glucose value up
    // or down. This effectively zoom in or out on the chart.
    func scale(_ scale : CGFloat, keepScale : Bool) {
        
        let oldValue = maxYDisplayValue
        var scaleUnequalZero = scale
        if (scaleUnequalZero == 0.0) {
            // take care to avoid a division by zero
            scaleUnequalZero = 0.01
        }
        let newMaxYDisplayValue = max(min(maxYDisplayValue * 1 / scaleUnequalZero, 400), 180)
        
        if newMaxYDisplayValue == oldValue {
            // scale is still the same -> nothing to do
            return
        }
        
        paintChart(oldBloodSugarDays, newCanvasWidth: canvasWidth, maxYDisplayValue: newMaxYDisplayValue, moveToLatestValue: false, displayDaysLegend: false, useConstrastfulColors: false, showYesterdaysBgs: self.showYesterdaysBgs)
        
        if keepScale {
            
            UserDefaultsRepository.maximumBloodGlucoseDisplayed.value = Float(newMaxYDisplayValue)
        } else {
            // restore the old value so that the next scale request is always
            // in relation to the original unscaled value
            // only after the pinch gesture ended, the new maxXDisplayValue is calculated.
            maxYDisplayValue = oldValue
        }
    }
    
    // Leaves the position as is - but the min or max Position if the 
    // chart would be outside of the screen
    fileprivate func normalizedXPosition(_ x : CGFloat) -> CGFloat {

        if isTooMuchLeft(x) {
            return minXPosition
        } else if isTooMuchRight(x) {
            return maxXPosition
        } else {
            return x
        }
    }
    
    fileprivate func moveXTranslationPosition(_ x : CGFloat) {
        stopMovingToLatestValue()
        let newXPosition = chartNode.position.x + CGFloat(x)
        chartNode.position = CGPoint(x: normalizedXPosition(newXPosition), y: chartNode.position.y)
    }
    
    fileprivate func isTooMuchLeft(_ newXPosition : CGFloat) -> Bool {
        return newXPosition < minXPosition
    }
    
    fileprivate func isTooMuchRight(_ newXPosition: CGFloat) -> Bool {
        return newXPosition > maxXPosition
    }
    
    fileprivate func wooberBackToRight(_ chartNode : SKNode, action : SKAction?) {
        let moveActionToLeft = SKAction.moveBy(x: 35, y: 0, duration: 0.2);
        let moveActionBackToMaxXPosition = SKAction.move(to: CGPoint(x: -canvasWidth + size.width, y: 0), duration: 0.2)
        
        chartNode.removeAllActions()
        var actions = [moveActionToLeft, moveActionBackToMaxXPosition]
        if action != nil {
            actions.insert(action!, at: 0)
        }
        chartNode.run(SKAction.sequence(actions))
    }
    
    fileprivate func wooberBackToLeft(_ chartNode : SKNode, action : SKAction?) {
        let moveActionToRight = SKAction.moveBy(x: -35, y: 0, duration: 0.2);
        let moveActionBackToMinXPosition = SKAction.move(to: CGPoint(x: 0, y: 0), duration: 0.2)
        moveActionBackToMinXPosition.timingMode = SKActionTimingMode.easeOut
        
        chartNode.removeAllActions()
        var actions = [moveActionToRight, moveActionBackToMinXPosition]
        if action != nil {
            actions.insert(action!, at: 0)
        }
        chartNode.run(SKAction.sequence(actions))
    }
}
