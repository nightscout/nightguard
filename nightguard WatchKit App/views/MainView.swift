//
//  ContentView.swift
//  nightguard WatchKit Extension
//
//  Created by Dirk Hermanns on 08.09.20.
//  Copyright © 2020 private. All rights reserved.
//

import SwiftUI
import SpriteKit
import Combine

struct MainView: View {
    
    @State var crownValue = 0.0
    @State private var selectionRemainder = 0.0
    private let crownStep = 15.0
    
    // update the ui every 15 seconds:
    let timer = Timer.publish(every: 15, on: .current, in: .common).autoconnect()
    let refreshDataOnAppBecameActiveNotification = NotificationCenter.default.publisher(for: .refreshDataOnAppBecameActive)
    
    @ObservedObject var viewModel: MainViewModel
    
    init(mainViewModel: MainViewModel) {
        
        self.viewModel = mainViewModel
   }

    private func rotateCrown(from previous: Double, to current: Double) {
        // Use the short distance when the continuous Crown wraps around.
        let delta = (current - previous).remainder(dividingBy: 10000)
        guard delta != 0, abs(delta) <= 1000 else { return }

        viewModel.chartInteractionDidChange()
        let scene = viewModel.skScene
        if scene.isSelecting {
            let distance = selectionRemainder + delta
            let steps = Int(distance / crownStep)
            selectionRemainder = distance - Double(steps) * crownStep
            if steps != 0 {
                scene.moveSelection(by: steps)
            }
            return
        }

        switch viewModel.crownMode {
        case .scroll:
            scene.moveChart(delta)
        case .zoom:
            scene.scale(1 + CGFloat(delta / 500), keepScale: true)
        }
    }

    private func selectReading(at location: CGPoint, chartWidth: CGFloat) {
        guard UserDefaultsRepository.watchProAccessAvailable.value, chartWidth > 0 else { return }

        let scene = viewModel.skScene
        selectionRemainder = 0
        let sceneX = location.x / chartWidth * scene.size.width
        viewModel.chartInteractionDidChange()
        if scene.isSelecting {
            scene.moveSelection(toSceneX: sceneX)
        } else {
            scene.activateSelection(atSceneX: sceneX)
        }
    }

    var body: some View {
        
            VStack() {
                HStack(spacing: 5, content: {
                    Text(UnitsConverter.mgdlToDisplayUnits(
                            viewModel.nightscoutData?.sgv ?? "---"))
                        .foregroundColor(viewModel.sgvColor)
                        .font(.system(size: 50))
                        .scaledToFill()
                        .minimumScaleFactor(0.5)
                        .frame(height: 55, alignment: .topLeading)
                    VStack(alignment: .leading, content: {
                        Text(
                            UnitsConverter.mgdlToDisplayUnitsWithSign(
                                String(describing: viewModel.nightscoutData?.bgdelta ?? 0)))
                            .foregroundColor(viewModel.sgvDeltaColor)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Text(viewModel.nightscoutData?.bgdeltaArrow ?? "-")
                            .foregroundColor(viewModel.arrowColor)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Text(viewModel.nightscoutData?.timeString ?? "-")
                            .foregroundColor(viewModel.timeColor)
                            .font(.system(size: 12))
                            .minimumScaleFactor(0.5)
                            .lineLimit(1)
                    })
                    ZStack(alignment: Alignment(horizontal: .trailing, vertical: .center), content: {
                        if #available(watchOSApplicationExtension 7.0, *) {
                            if (viewModel.active == true) {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle())
                                    .frame(width: 5, height: 5)
                            } else {
                                VStack(alignment: .trailing, spacing: nil, content: {
                                    HStack(spacing: 5){
                                        Text(viewModel.nightscoutData?.cob ?? "")
                                            .font(.system(size: 12))
                                            .minimumScaleFactor(0.5)
                                            .lineLimit(1)
                                        Text(viewModel.nightscoutData?.iob ?? "-")
                                            .font(.system(size: 12))
                                            .minimumScaleFactor(0.5)
                                            .lineLimit(1)
                                    }
                                    Text(viewModel.reservoir)
                                        .font(.system(size: 12))
                                        .foregroundColor(viewModel.reservoirColor)
                                        .minimumScaleFactor(0.5)
                                        .lineLimit(1)
                                    HStack(){
                                        Text(viewModel.nightscoutData?.battery ?? "-")
                                            .font(.system(size: 12))
                                            .foregroundColor(viewModel.uploaderBatteryColor)
                                            .minimumScaleFactor(0.5)
                                            .lineLimit(1)
                                    }
                                }).frame(minWidth: 0,
                                         maxWidth: .infinity,
                                         alignment: .bottomTrailing)
                            }
                        }
                    }).frame(maxWidth: .infinity)
                }).frame(minWidth: 0,
                         maxWidth: .infinity,
                         alignment: .topLeading)
                if viewModel.showCareAndLoopData {
                    HStack() {
                        Text(viewModel.cannulaAgeString ?? "?d ?h")
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .foregroundColor(viewModel.cannulaAgeColor)
                            .frame(maxWidth: .infinity,
                                   alignment: .leading)
                        Text(viewModel.sensorAgeString ?? "?d ?h")
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .foregroundColor(viewModel.sensorAgeColor)
                            .minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity)
                        Text(viewModel.batteryAgeString ?? "?d ?h")
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .foregroundColor(viewModel.batteryAgeColor)
                            .frame(maxWidth: .infinity,
                                   alignment: .trailing)
                    }.frame(minWidth: 0,
                            maxWidth: .infinity)
                    HStack(spacing: 5) {
                        Text(viewModel.activeProfile)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .frame(idealWidth: 100, maxWidth: .infinity, alignment: .leading)
                        Text(viewModel.temporaryBasal)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .frame(idealWidth: 100, maxWidth: .infinity)
                        Text(viewModel.temporaryTarget)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .font(.system(size: 10))
                            .frame(idealWidth: 100, maxWidth: .infinity, alignment: .trailing)
                    }.frame(minWidth: 0,
                            maxWidth: .infinity)
                }
                VStack() {
                    ZStack(alignment: Alignment(horizontal: .center, vertical: .bottom), content: {
                        GeometryReader { geometry in
                            SpriteView(scene: viewModel.skScene)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { location in
                                    selectReading(at: location, chartWidth: geometry.size.width)
                                }
                                .focusable(true)
                                .digitalCrownRotation(
                                    $crownValue,
                                    from: 0,
                                    through: 10000,
                                    by: crownStep,
                                    sensitivity: .high,
                                    isContinuous: true,
                                    isHapticFeedbackEnabled: true
                                )
                                .onChange(of: crownValue) { previous, current in
                                    rotateCrown(from: previous, to: current)
                                }
                        }
                        VStack() {
                            Text(viewModel.alarmRuleMessage)
                                .padding(15)
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundColor(
                                    Color(UIColor.nightguardRed()))
                        }
                        .allowsHitTesting(false)
                    })
                }.frame(minWidth: 0,
                        maxWidth: .infinity,
                        minHeight: 0,
                        maxHeight: .infinity)
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .edgesIgnoringSafeArea(.bottom)
            .onAppear() {
                viewModel.watchMainViewDidAppear()
            }
            .onReceive(timer) { _ in
                viewModel.refreshWatchDataIfReady()
            }
            .onReceive(refreshDataOnAppBecameActiveNotification) { _ in
                viewModel.chartDidBecomeActive()
                viewModel.refreshWatchDataIfReady()
            }
            .onDisappear() {
                viewModel.chartDidDisappear()
            }
            .onChange(of: viewModel.crownMode) { _, _ in
                viewModel.skScene.deactivateSelection()
            }
    }
}

struct MainView_Previews: PreviewProvider {
    static var previews: some View {
        MainView(mainViewModel: MainViewModel())
    }
}
