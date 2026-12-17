// Desk Buddy Voice (macOS). A tiny background app the bridge builds once with
// the Swift compiler from Apple's Command Line Tools. It owns the microphone and
// macOS speech recognition, so macOS asks "Desk Buddy Voice would like to access
// the microphone / speech recognition" once, and never needs any settings.
//
// Protocol on 127.0.0.1:47322, one command per connection:
//   "start\n" -> starts listening, replies "ok" or "error: <why>"
//   "stop\n"  -> stops listening, replies "text: <what was said>"
//   "cancel\n"-> stops listening and throws it away, replies "ok"
//   "mark <id>\t<app bundle id or ->\n" -> remembers the window in front right now
//                    (where that Claude Code chat lives), but only if it belongs to
//                    that app, replies "ok" or "skipped"
//   "send <id>\t<app bundle id or ->\t<text>\n" -> brings that window (or, if it was
//                    never marked, that app) to the front, pastes the text and
//                    presses Return, replies "ok" or "error: <why>"
import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import Network
import Speech

let voicePort: NWEndpoint.Port = 47322

final class Listener {
    // macOS speech recognition has two habits on long speech: after a pause it may
    // start the transcript over (keeping only the newest words), or it may end the
    // recognition session early. So we keep every segment we've seen ("committed"),
    // and start a fresh session whenever one ends while the head is still held.
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?   // guarded by reqLock (the audio thread reads it)
    private let reqLock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private let state = DispatchQueue(label: "voice.state")
    private var committed: [String] = []      // finished segments, in order
    private var latest = ""                   // the segment being heard now
    private var stopping = false
    private var finished = false              // the last session has delivered its final text
    private var session = 0                   // ignore callbacks from sessions we replaced
    private var tapInstalled = false
    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { status in
            NSLog("speech permission: \(status.rawValue)")
        }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            NSLog("microphone permission: \(ok)")
        }
    }

    func start() -> String {
        teardown()
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: break
        case .notDetermined: requestPermissions(); return "error: waiting for speech permission"
        default: return "error: speech permission denied"
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined: requestPermissions(); return "error: waiting for microphone permission"
        default: return "error: microphone permission denied"
        }
        guard let rec = recognizer, rec.isAvailable else { return "error: speech recognition unavailable" }

        state.sync { committed = []; latest = ""; stopping = false; finished = false }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "error: no microphone" }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.reqLock.lock(); let req = self.request; self.reqLock.unlock()
            req?.append(buffer)
        }
        tapInstalled = true
        state.sync { startSession(rec) }
        engine.prepare()
        do { try engine.start() } catch {
            teardown()
            return "error: microphone did not start (\(error.localizedDescription))"
        }
        return "ok"
    }

    // Runs on `state`.
    private func startSession(_ rec: SFSpeechRecognizer) {
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        session += 1
        let mine = session
        reqLock.lock(); request = req; reqLock.unlock()
        task = rec.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            self.state.async {
                guard mine == self.session else { return }
                if let r = result { self.heard(r.bestTranscription.formattedString) }
                let ended = (result?.isFinal ?? false) || error != nil
                guard ended else { return }
                self.commitLatest()
                if self.stopping { self.finished = true }
                else { self.startSession(rec) }           // macOS ended it early: keep listening
            }
        }
    }

    // Runs on `state`. A new partial transcript of the current segment.
    private func heard(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        // If the new text doesn't continue the old one, macOS started over after a pause:
        // keep what we had as a finished segment.
        let head = String(latest.lowercased().prefix(6))
        if latest.count >= 15, !t.lowercased().hasPrefix(head), t.count < latest.count {
            committed.append(latest)
        }
        latest = t
    }

    // Runs on `state`.
    private func commitLatest() {
        if !latest.isEmpty { committed.append(latest); latest = "" }
    }

    func stop() -> String {
        guard request != nil || task != nil else { return "text: " }
        Thread.sleep(forTimeInterval: 0.25)            // don't clip the last word
        state.sync { stopping = true }
        stopAudio()
        reqLock.lock(); let req = request; reqLock.unlock()
        req?.endAudio()
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            if state.sync(execute: { finished }) { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let text = state.sync { () -> String in
            commitLatest()
            return committed.joined(separator: " ")
        }
        teardown()
        return "text: " + text.replacingOccurrences(of: "\n", with: " ")
    }

    func cancel() -> String { teardown(); return "ok" }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
    }

    private func teardown() {
        stopAudio()
        state.sync { session += 1; stopping = true }  // silences callbacks from the old session
        task?.cancel(); task = nil
        reqLock.lock(); request = nil; reqLock.unlock()
    }
}

// The app whose window is in front, read from the live window list. (NSWorkspace's
// frontmostApplication goes stale in a background helper like this one.)
func frontPID() -> pid_t? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
    let me = ProcessInfo.processInfo.processIdentifier
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        if let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me { return pid }
    }
    return nil
}

// Typing into the user's Claude Code chat. Needs Accessibility permission.
final class Typist {
    private struct Target { let pid: pid_t; let window: AXUIElement?; let bundle: String? }
    private var targets: [String: Target] = [:]

    static func trusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    func mark(_ id: String, _ bundle: String) -> String {
        guard let pid = frontPID(), let app = NSRunningApplication(processIdentifier: pid)
        else { return "error: no app in front" }
        // Hooks can fire while another app is in front (a chat opening in the background,
        // or the Claude desktop app starting a session while you're in Terminal). Marking
        // then would aim this chat at the wrong app, so only mark the chat's own app.
        if bundle != "-", app.bundleIdentifier != bundle { return "skipped" }
        var window: AXUIElement?
        if Typist.trusted(prompt: false) {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(AXUIElementCreateApplication(app.processIdentifier),
                                             kAXFocusedWindowAttribute as CFString, &value) == .success,
               let v = value, CFGetTypeID(v) == AXUIElementGetTypeID() {
                window = (v as! AXUIElement)
            }
        }
        let t = Target(pid: app.processIdentifier, window: window, bundle: app.bundleIdentifier)
        if targets.count > 50 { targets.removeAll() }
        targets[id] = t
        return "ok"
    }

    func send(_ id: String, _ bundle: String, _ text: String) -> String {
        guard Typist.trusted(prompt: true) else { return "error: accessibility permission" }
        var target = targets[id]
        if let t = target, NSRunningApplication(processIdentifier: t.pid)?.isTerminated ?? true { target = nil }
        if let t = target, bundle != "-", t.bundle != bundle { target = nil }   // marked in the wrong app
        if target == nil, bundle != "-",
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first {
            target = Target(pid: running.processIdentifier, window: nil, bundle: bundle)
        }
        guard let t = target, let app = NSRunningApplication(processIdentifier: t.pid), !app.isTerminated
        else { return "error: chat window gone" }

        // Bring the chat's app and window to the front.
        let axApp = AXUIElementCreateApplication(t.pid)
        DispatchQueue.main.sync { _ = app.activate(options: [.activateAllWindows]) }
        AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        if let w = t.window {
            AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline, frontPID() != t.pid {
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard frontPID() == t.pid else { return "error: could not focus chat" }
        Thread.sleep(forTimeInterval: 0.15)

        // Paste (faster and layout-proof compared to typing), press Return, put the clipboard back.
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        pb.clearContents(); pb.setString(text, forType: .string)
        key(9, flags: .maskCommand)                    // V
        Thread.sleep(forTimeInterval: 0.35)
        key(36)                                        // Return
        Thread.sleep(forTimeInterval: 0.5)
        if let s = saved { pb.clearContents(); pb.setString(s, forType: .string) }
        return "ok"
    }

    private func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.02)
        }
    }
}

let listener = Listener()
let typist = Typist()
let commands = DispatchQueue(label: "voice.commands")   // never the main queue: stop() waits

func serve(_ conn: NWConnection) {
    conn.start(queue: commands)
    conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
        let cmd = String(decoding: data ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let reply: String
        if cmd.hasPrefix("mark ") {
            let f = cmd.dropFirst(5).split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            reply = typist.mark(f[0], f.count > 1 ? f[1] : "-")
        } else if cmd.hasPrefix("send ") {
            let f = cmd.dropFirst(5).split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            reply = f.count == 3 ? typist.send(f[0], f[1], f[2]) : "error: bad send"
        } else {
            switch cmd {
            case "start": reply = listener.start()
            case "stop": reply = listener.stop()
            case "cancel": reply = listener.cancel()
            case "ping": reply = "pong"
            default: reply = "error: unknown command"
            }
        }
        conn.send(content: (reply + "\n").data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
    }
}

let params = NWParameters.tcp
params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: voicePort)
params.allowLocalEndpointReuse = true
guard let server = try? NWListener(using: params) else { exit(0) }
server.newConnectionHandler = serve
server.stateUpdateHandler = { state in
    if case .failed = state { exit(0) }                // port taken: another copy is running
}
server.start(queue: commands)
listener.requestPermissions()                          // ask once, right away, not on the first press
_ = Typist.trusted(prompt: true)                       // and for typing into the Claude Code chat
// A real app run loop, not dispatchMain(): without it macOS never updates
// NSWorkspace.frontmostApplication, so it stays stuck on whatever app was in front
// at launch (and the Claude desktop app is never seen in front).
let nsApp = NSApplication.shared
nsApp.setActivationPolicy(.accessory)
nsApp.run()
