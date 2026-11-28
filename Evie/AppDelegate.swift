//
//  AppDelegate.swift
//  Evie
//
//  Created by Pranav Vanparty on 11/24/26.
//

import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    var eviePanel: NSPanel?
    let hotKeyMonitor: HotKeyMonitor = HotKeyMonitor()
    let clock = ContinuousClock()
    let state = EvieState()
    let speechUtil: SpeechUtil = SpeechUtil()
    var startTask: Task<Void, Never>?
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        permissionChecks()
        warmUp()
        
        let screenFrame = NSScreen.main?.frame ?? NSRect(x:0,y:0,width: 1440, height: 900)
        let eviePanel = NSPanel(
            contentRect: screenFrame,
            styleMask: [.borderless,.nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        self.eviePanel = eviePanel
        eviePanel.backgroundColor = .clear //NSColor.red.withAlphaComponent(0.3)
        eviePanel.isFloatingPanel = true
        eviePanel.ignoresMouseEvents = true
        eviePanel.collectionBehavior = [
            .canJoinAllSpaces,
            .auxiliary,
            .stationary,
            .ignoresCycle
        ]
        
        setUpMonitors()
        
        let contentview = NSHostingView(
            rootView: EvieView(state: state, size: screenFrame.size)
        )
        contentview.sizingOptions = []
        eviePanel.contentView = contentview
        
        eviePanel.orderFrontRegardless()
        
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        hotKeyMonitor.stop()
    }
    
    func permissionChecks() {
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            print("asked for access")
            // ToDo: Add something that takes them to settings to change this
        }
    }
    
    func warmUp() {
        // Captrue Warm up
        Task {
            do {
                _ = try await ScreenCapture.capture(includedWindowIds: [])
            } catch {
                print("Failed to warm up capture \(error)")
            }
        }
    }
    
    func setUpMonitors() {
        let mouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved,.leftMouseDragged]) {event in
                self.state.position = NSEvent.mouseLocation
            }
            
        hotKeyMonitor.start()
        hotKeyMonitor.onPress = {
            self.state.isListening = true
            self.state.transcript = ""
            
            // Keep a handle on the startup so onRelease can wait for it
            self.startTask = Task { @MainActor in
                do {
                    try await self.speechUtil.listenAndAnalyze()
                } catch {
                    print("Speech start failed: \(error)")
                }
            }
        }
        hotKeyMonitor.onRelease = {
            self.state.isListening = false
            Task { @MainActor in
                do {
                    // Make sure startup finished before stopping
                    await self.startTask?.value
                    
                    let ids:[Int] = []
                    let (img, transcript) = try await (
                        ScreenCapture.capture(includedWindowIds: ids),
                        self.speechUtil.stopAndGetText()
                    )
                    self.state.capture = img
                    self.state.transcript = transcript
                    print("You Said: ", transcript)
                    
                } catch {
                    print("Failed to capture \(error)")
                }
            }
        }
    }
}
