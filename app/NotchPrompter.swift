// Notch Prompter: a teleprompter that hangs from the MacBook notch (right under the camera).
// Two modes: Voice (follows you with on-device speech recognition) and Auto-scroll (timed, adjustable speed).
// Control window: paste/edit the script, play/pause, line nav, text size, speed, width.
import AppKit
import SwiftUI
import Speech
import AVFoundation
import Combine
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Script

struct Line { let text: String; let words: [String]; let pauseAfter: Bool }

func norm(_ s: String) -> String {
    s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
}

func parseScript(_ raw: String) -> [Line] {
    // Markdown script files: body = text after the first "---" line. Plain pasted text: everything.
    let parts = raw.components(separatedBy: "\n---")
    let md = parts.count >= 2
    let body = md ? parts[1] : raw
    var out: [Line] = []
    for var l in body.components(separatedBy: "\n") {
        l = l.trimmingCharacters(in: .whitespaces)
        if l.isEmpty || l.hasPrefix("#") || l.hasPrefix(">") || (md && l.hasPrefix("- ")) { continue }
        let pause = l.contains("//")
        let clean = l.replacingOccurrences(of: "//", with: " ").replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "*", with: "")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        var cur = ""
        for ch in clean {
            cur.append(ch)
            if ".?!".contains(ch), cur.split(separator: " ").count >= 3 { add(cur, pause, &out); cur = "" }
        }
        add(cur, pause, &out)
    }
    return out
}
private func add(_ s: String, _ pause: Bool, _ out: inout [Line]) {
    let t = s.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return }
    let ws = t.split(separator: " ").map { norm(String($0)) }.filter { !$0.isEmpty }
    out.append(Line(text: t, words: ws, pauseAfter: pause))
}

// MARK: - Model

enum Mode: String, CaseIterable { case voice = "Voice", auto = "Auto-scroll" }

final class Prompter: ObservableObject {
    @Published var lines: [Line] = []
    @Published var line = 0
    @Published var word = 0
    @Published var playing = false
    @Published var status = "Press ▶ or ⌃⌥Space to start"
    @Published var heard = ""
    @Published var text = ""                      // the script text shown in the editor

    // Settings (saved)
    @Published var mode: Mode { didSet { save(); if playing { stop(); play() } } }
    @Published var fontSize: Double { didSet { save() } }
    @Published var wpm: Double { didSet { save() } }
    @Published var width: Double { didSet { save() } }
    @Published var context: Double { didSet { save() } }     // lines shown before and after

    var path: String
    private var mtime: Date?
    private let ud = UserDefaults.standard
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-IE")) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
    private var engine = AVAudioEngine()
    private var lastBufferAt = Date()
    private var buffers = 0
    private var configObs: NSObjectProtocol?
    private var retrying = false
    private var session = 0
    private var peak: Float = 0
    private var lastLevelLog = Date()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var watchdog: Timer?
    private var hold = 0.0                         // auto-scroll: seconds left to wait at a pause

    init(path: String) {
        self.path = path
        mode = Mode(rawValue: ud.string(forKey: "mode") ?? "") ?? .voice
        fontSize = ud.object(forKey: "fontSize") as? Double ?? 27
        wpm = ud.object(forKey: "wpm") as? Double ?? 130
        width = ud.object(forKey: "width") as? Double ?? 640
        context = ud.object(forKey: "context") as? Double ?? 5
        reload()
    }
    private func save() {
        ud.set(mode.rawValue, forKey: "mode"); ud.set(fontSize, forKey: "fontSize")
        ud.set(wpm, forKey: "wpm"); ud.set(width, forKey: "width"); ud.set(context, forKey: "context")
    }

    // MARK: script
    func reload() {
        guard let s = try? String(contentsOfFile: path, encoding: .utf8) else { status = "Can't read \(path)"; return }
        mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        text = s
        lines = parseScript(s); line = min(line, max(0, lines.count - 1)); word = 0
    }
    func reloadIfChanged() {
        let m = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        if m != mtime { reload() }
    }
    /// Apply text typed/pasted in the control window: saves it to the current script file.
    /// Pasted text goes into the app's own scratch file, so it never overwrites a script you opened.
    func pasteAsNew(_ s: String) {
        let scratch = NSString(string: "~/Documents/Notch Prompter Script.md").expandingTildeInPath
        path = scratch; UserDefaults.standard.set(scratch, forKey: "script")
        applyText(s)
    }
    func applyText(_ s: String) {
        text = s
        try? s.write(toFile: path, atomically: true, encoding: .utf8)
        mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        lines = parseScript(s); line = 0; word = 0
    }

    // MARK: transport
    func next() { if line < lines.count - 1 { line += 1 }; word = 0; hold = 0 }
    func prev() { if line > 0 { line -= 1 }; word = 0; hold = 0 }
    func restart() { line = 0; word = 0; hold = 0 }
    func toggle() { playing ? stop() : play() }
    func play() { mode == .voice ? startVoice() : startAuto() }
    func stop() {
        playing = false; timer?.invalidate(); timer = nil; watchdog?.invalidate(); watchdog = nil; stopAudio()
        status = "Paused"
    }
    func bigger() { fontSize = min(56, fontSize + 2) }
    func smaller() { fontSize = max(14, fontSize - 2) }
    func faster() { wpm = min(260, wpm + 10) }
    func slower() { wpm = max(50, wpm - 10) }

    // MARK: auto-scroll
    private func startAuto() {
        playing = true; status = "Auto-scroll"
        timer?.invalidate()
        let tick = 0.05
        var acc = 0.0
        timer = Timer.scheduledTimer(withTimeInterval: tick, repeats: true) { [weak self] _ in
            guard let self, self.playing, !self.lines.isEmpty else { return }
            if self.hold > 0 { self.hold -= tick; return }
            acc += tick * self.wpm / 60
            while acc >= 1 {
                acc -= 1
                let l = self.lines[self.line]
                if self.word < l.words.count { self.word += 1 }
                if self.word >= l.words.count {
                    if self.line >= self.lines.count - 1 { self.stop(); self.status = "End"; return }
                    self.hold = l.pauseAfter ? 1.2 : 0.45
                    self.line += 1; self.word = 0; acc = 0
                    break
                }
            }
        }
    }

    // MARK: voice following
    private func startVoice() {
        SFSpeechRecognizer.requestAuthorization { auth in
            DispatchQueue.main.async {
                guard auth == .authorized else { self.status = "Allow Speech Recognition in System Settings › Privacy"; return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else { self.status = "Allow Microphone in System Settings › Privacy"; return }
                        self.begin()
                    }
                }
            }
        }
    }

    /// Log for debugging mic sharing: ~/Library/Logs/NotchPrompter.log
    static func log(_ m: String) {
        let url = URL(fileURLWithPath: NSString(string: "~/Library/Logs/NotchPrompter.log").expandingTildeInPath)
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(m)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }

    private func begin() {
        stopAudio()
        // A brand-new engine every time: when another app (Photo Booth, QuickTime, Zoom...) starts using the mic,
        // macOS reconfigures the input and an old engine silently stops delivering audio.
        engine = AVAudioEngine()
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { waitForMic("no input format"); return }

        lastHeardAt = Date(); lastBufferAt = Date()
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            self.request?.append(buf)
            self.lastBufferAt = Date(); self.buffers += 1
            if let ch = buf.floatChannelData?[0] {
                var peak: Float = 0; for i in 0..<Int(buf.frameLength) { peak = max(peak, abs(ch[i])) }
                self.peak = max(self.peak, peak)
            }
        }
        engine.prepare()
        do { try engine.start() } catch { waitForMic("start failed: \(error.localizedDescription)"); return }
        Prompter.log("listening: \(Int(fmt.sampleRate)) Hz, \(fmt.channelCount) ch, device input ok")

        // Reconnect immediately when the mic gets reconfigured (another app starts/stops recording).
        if let o = configObs { NotificationCenter.default.removeObserver(o) }
        configObs = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.playing, self.mode == .voice else { return }
            Prompter.log("mic configuration changed -> reconnecting")
            self.begin()
        }

        playing = true; retrying = false
        status = recognizer.supportsOnDeviceRecognition ? "Listening (on-device)" : "Listening"
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.playing, self.mode == .voice else { return }
            if Date().timeIntervalSince(self.lastBufferAt) > 1.5 { Prompter.log("no audio for 1.5 s -> reconnecting"); self.begin(); return }
            if Date().timeIntervalSince(self.lastHeardAt) > 4 { self.lastHeardAt = Date(); self.startRecognizer() }
            if Date().timeIntervalSince(self.lastLevelLog) > 5 {
                Prompter.log(String(format: "mic ok: %d buffers, peak level %.3f", self.buffers, self.peak))
                self.peak = 0; self.lastLevelLog = Date()
            }
        }
        startRecognizer()
    }

    /// (Re)start only the speech recognizer, keeping the mic/engine running.
    private func startRecognizer() {
        task?.cancel(); request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = Array(Set(lines.flatMap { $0.text.split(separator: " ").map(String.init) })).prefix(100).map { $0 }
        request = req; lastHeardCount = 0; lastHeardAt = Date()
        session += 1
        let mySession = session
        task = recognizer.recognitionTask(with: req) { [weak self] res, err in
            guard let self else { return }
            // Ignore callbacks from sessions we already replaced (cancelling them reports an error).
            guard mySession == self.session else { return }
            if let res {
                let ws = res.bestTranscription.segments.map { norm($0.substring) }.filter { !$0.isEmpty }
                DispatchQueue.main.async { self.follow(ws) }
            }
            if err != nil || (res?.isFinal ?? false) {
                if let err { Prompter.log("recognizer ended: \(err.localizedDescription)") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if mySession == self.session && self.playing && self.mode == .voice { self.startRecognizer() } }
            }
        }
    }


    /// Mic busy/unavailable for a moment: keep trying every second instead of giving up.
    private func waitForMic(_ why: String) {
        Prompter.log("waiting for mic: \(why)")
        playing = true; retrying = true
        status = "Waiting for mic…"
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            guard let self, self.playing, self.mode == .voice else { return }
            self.begin()
        }
    }

    private func stopAudio() {
        session += 1
        task?.cancel(); task = nil; request?.endAudio(); request = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }

    // MARK: matching
    // Every partial result re-aligns the LAST few heard words against a window of the script
    // (start of the current line ... ~40 words ahead, across lines). Misheard or dropped words
    // only lower the score a little, so one bad word can never freeze it, and if you've moved on
    // to the next line the best match is simply found there.
    private var lastHeardAt = Date()
    private var lastHeardCount = 0

    private var flat: [(line: Int, idx: Int, w: String)] {
        lines.enumerated().flatMap { (li, l) in l.words.enumerated().map { (li, $0.offset, $0.element) } }
    }
    private func globalPos() -> Int {
        var g = 0; for i in 0..<min(line, lines.count) { g += lines[i].words.count }; return g + word
    }

    static let numWords = ["0":"zero","1":"one","2":"two","3":"three","4":"four","5":"five","6":"six","7":"seven","8":"eight","9":"nine","10":"ten"]
    static func canon(_ w: String) -> String { numWords[w] ?? w }
    /// Very common words appear on almost every line, so they barely count as evidence of where you are.
    static let stop: Set<String> = ["the","a","an","and","or","but","so","to","of","in","on","at","for","with","is","it","its","i","im","ive","you","youre","your","me","my","we","that","this","be","was","are","just","like","its","if","there","theres","not","do","dont","have","has","what","when","how","up","out","all","one","by","as","from"]
    static func weight(_ w: String) -> Double { stop.contains(w) ? 0.3 : 1 }
    private var pendingJ = -1      // far jump waiting for a second confirming update

    static func lev(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }; if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
    /// 1 = same word, ~0.6-0.9 = probably the same word misheard, 0 = different
    static func sim(_ x: String, _ y: String) -> Double {
        let a = canon(x), b = canon(y)
        if a == b { return 1 }
        if a.count <= 2 || b.count <= 2 { return 0 }
        let d = lev(Array(a), Array(b)), m = max(a.count, b.count)
        let r = 1 - Double(d) / Double(m)
        if a.hasPrefix(b) || b.hasPrefix(a) { return max(r, 0.75) }
        return r >= 0.6 ? r : 0
    }

    func follow(_ heardWords: [String]) {
        heard = heardWords.suffix(6).joined(separator: " ")
        if heardWords.count != lastHeardCount { lastHeardAt = Date(); lastHeardCount = heardWords.count }
        let H = Array(heardWords.suffix(6))
        guard !H.isEmpty, !lines.isEmpty else { return }
        let F = flat, pos = globalPos()
        let lineStart = pos - word
        let lo = max(0, lineStart), hi = min(F.count - 1, pos + 40)
        guard lo <= hi else { return }

        var best = -1.0, bestJ = -1
        for j in lo...hi {
            // align H (in order) to script words ending at j; the last script word j must match one of the last 2 heard words
            let sStart = max(0, j - 8)
            let S = F[sStart...j].map { $0.w }
            let n = H.count, m = S.count
            var dp = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: n + 1)
            for i in 1...n { for k in 1...m {
                let sc = Prompter.sim(H[i - 1], S[k - 1]) * Prompter.weight(S[k - 1])
                dp[i][k] = max(dp[i - 1][k], dp[i][k - 1], sc > 0 ? dp[i - 1][k - 1] + sc : 0)
            } }
            // anchor on the word you JUST said (full weight, even for "the"); the one before only as a weak fallback
            let lastHit = Prompter.sim(H[n - 1], S[m - 1])
            let endMatch = lastHit > 0 ? lastHit : (n >= 2 ? Prompter.sim(H[n - 2], S[m - 1]) * 0.4 : 0)
            guard endMatch > 0 else { continue }
            var score = dp[n][m] + endMatch * 0.5
            let dist = j + 1 - pos
            // prefer staying close: small cost within the current/next line, much bigger beyond that
            let nextLineEnd = F.indices.contains(pos) ? (F[pos...].firstIndex(where: { $0.line > line + 1 }) ?? F.count) : F.count
            if dist < 0 { score -= Double(-dist) * 0.06 }
            else if j < nextLineEnd { score -= Double(dist) * 0.03 }
            else { score -= Double(dist) * 0.08 }
            if score > best { best = score; bestJ = j }
        }
        // need ~2 matching words, or one solid long word right next to where we are
        // Evidence check: one of the last 3 words you said must be a real (non-filler) word found right there in the script.
        if bestJ >= 0 {
            let local = F[max(0, bestJ - 4)...bestJ].map { $0.w }
            let content = H.suffix(3).contains { h in Prompter.weight(h) == 1 && local.contains { Prompter.sim(h, $0) >= 0.6 } }
            if !content { return }
        }
        let near = bestJ >= 0 && abs(bestJ + 1 - pos) <= 3 && F[bestJ].w.count >= 4 && Prompter.weight(F[bestJ].w) == 1
        guard bestJ >= 0, best >= 1.6 || (near && best >= 1.0) else { return }
        // Jumping past the next line needs strong evidence AND the same answer on two updates in a row.
        if F[bestJ].line > line + 1 {
            guard best >= 2.6 else { return }
            if pendingJ < 0 || F[pendingJ].line != F[bestJ].line { pendingJ = bestJ; return }
        }
        pendingJ = -1

        let t = F[bestJ]
        if ProcessInfo.processInfo.environment["NP_SIM"] == "1" { print(String(format: "  match H=[%@] pos=%d -> j=%d (line %d word %d) score %.2f", H.joined(separator: " "), pos, bestJ, t.line + 1, t.idx + 1, best)) }
        line = t.line; word = t.idx + 1
        if word >= lines[line].words.count, line < lines.count - 1 {
            let target = line + 1, delay = lines[line].pauseAfter ? 0.9 : 0.35
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if self.line == target - 1 && self.word >= self.lines[self.line].words.count { self.line = target; self.word = 0 }
            }
        }
    }

    /// Test mode (NP_SIM=1): fake a messy speaker and check where the prompter ends up after each phrase.
    func simulate() {
        playing = true; status = "simulating"
        let L = lines.map { $0.words }
        // (what the recognizer "heard", expected line number after it)
        var steps: [([String], Int)] = []
        var l0 = L[0]; l0[8] = "chants"; l0[13] = "bhind"; steps.append((l0, 1))               // 2 misheard words
        var l1 = L[1]; l1.remove(at: 1); steps.append((l1, 2))                                  // dropped word
        steps.append((L[2], 3))
        steps.append((["um", "blah", "okay"], 3))                                               // mumbling: stay put
        steps.append((L[3], 4))
        steps.append((L[5], 6))                                                                 // skipped line 5 entirely
        steps.append((["eye", "started", "won", "the", "gree"], 7))                             // badly misheard
        steps.append((L[7], 8)); steps.append((Array(L[7].prefix(2)) + L[7], 8))                // retake of line 8
        steps.append((L[8], 9))
        steps.append((["you", "know", "i", "think", "that", "you", "are", "behind"], 9))            // filler made of common words
        steps.append((["and", "for", "a", "long", "time"], 10))                                    // start of the next line
        steps.append((["it", "is", "what", "it", "is", "you", "know"], 10))                         // more filler: no jump
        var said: [String] = []
        var t = 0.0, pass = 0
        for (k, (ws, exp)) in steps.enumerated() {
            for w in ws {
                t += 0.22
                DispatchQueue.main.asyncAfter(deadline: .now() + t) { said.append(w); self.follow(said) }
            }
            t += 0.6
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                let ok = self.line + 1 == exp || (self.line + 1 == exp + 1 && self.word == 0)
                if ok { pass += 1 }
                print("STEP \(k + 1): heard \"\(ws.joined(separator: " "))\" -> line \(self.line + 1) word \(self.word)  expected line \(exp)  \(ok ? "OK" : "FAIL")")
                if k == steps.count - 1 { print("RESULT \(pass)/\(steps.count)") }
            }
        }
    }
}

// MARK: - Notch view

struct PromptView: View {
    @ObservedObject var p: Prompter
    let notchH: CGFloat
    @State private var hover = ProcessInfo.processInfo.environment["NP_HOVER"] == "1"

    var body: some View {
        let fs = CGFloat(p.fontSize)
        VStack(spacing: fs * 0.16) {
            Spacer().frame(height: notchH)
            if p.lines.isEmpty {
                Text("Paste a script in the control window").foregroundColor(.gray).font(.system(size: 15))
            } else {
                let k = Int(p.context)
                ForEach((0..<k).reversed(), id: \.self) { d in            // lines before, oldest at top
                    let i = p.line - 1 - d
                    Text(i >= 0 ? p.lines[i].text : " ")
                        .font(.system(size: fs * 0.55, design: .rounded))
                        .foregroundColor(.white.opacity(0.32 - Double(d) * 0.045)).lineLimit(1)
                }
                current.font(.system(size: fs, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                    .frame(minHeight: fs * 2.5)
                ForEach(0..<max(k, 1), id: \.self) { d in                 // lines after
                    let i = p.line + 1 + d
                    Text(i < p.lines.count ? p.lines[i].text : (i == p.lines.count ? "— end —" : " "))
                        .font(.system(size: fs * (d == 0 ? 0.66 : 0.58), design: .rounded))
                        .foregroundColor(.white.opacity((d == 0 ? 0.6 : 0.46) - Double(d) * 0.05)).lineLimit(1)
                }
            }
            if hover { controls } else { statusLine }
        }
        .padding(.horizontal, 26).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(NotchShape().fill(Color.black))
        .onHover { hover = $0 }
        .contextMenu {
            Button(p.playing ? "Pause" : "Play") { p.toggle() }
            Button("Controls & script…") { NotificationCenter.default.post(name: .openControls, object: nil) }
            Divider()
            Button("Hide prompter (⌃⌥H to bring back)") { NotificationCenter.default.post(name: .closePrompter, object: nil) }
            Button("Quit Notch Prompter") { NSApp.terminate(nil) }
        }
    }

    var statusLine: some View {
        HStack(spacing: 8) {
            Circle().fill(p.playing ? Color.red : Color.gray).frame(width: 7, height: 7)
            Text(p.playing && p.mode == .voice ? "\(p.line + 1)/\(p.lines.count)  ·  \(p.heard)"
                 : p.playing ? "\(p.line + 1)/\(p.lines.count)  ·  \(Int(p.wpm)) wpm" : p.status)
                .font(.system(size: 11, design: .rounded)).foregroundColor(.white.opacity(0.4)).lineLimit(1)
        }.frame(height: 24)
    }

    // Hover the notch to get controls right there
    var controls: some View {
        HStack(spacing: 4) {
            btn("backward.end.fill") { p.restart() }
            btn("chevron.left") { p.prev() }
            btn(p.playing ? "pause.fill" : "play.fill", big: true) { p.toggle() }
            btn("chevron.right") { p.next() }
            Divider().frame(height: 14).background(Color.white.opacity(0.2))
            btn("textformat.size.smaller") { p.smaller() }
            btn("textformat.size.larger") { p.bigger() }
            if p.mode == .auto {
                Divider().frame(height: 14).background(Color.white.opacity(0.2))
                btn("tortoise.fill") { p.slower() }
                Text("\(Int(p.wpm))").font(.system(size: 11, design: .rounded)).foregroundColor(.white.opacity(0.6)).frame(width: 28)
                btn("hare.fill") { p.faster() }
            }
            Divider().frame(height: 14).background(Color.white.opacity(0.2))
            Button(p.mode == .voice ? "Voice" : "Auto") { p.mode = p.mode == .voice ? .auto : .voice }
                .buttonStyle(.plain).font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundColor(.white.opacity(0.75)).padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.12)))
            btn("slider.horizontal.3") { NotificationCenter.default.post(name: .openControls, object: nil) }
            btn("xmark") { NotificationCenter.default.post(name: .closePrompter, object: nil) }
        }.frame(height: 24)
    }

    func btn(_ icon: String, big: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: icon).font(.system(size: big ? 14 : 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.85)).frame(width: big ? 30 : 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(big ? 0.18 : 0.08)))
        }.buttonStyle(.plain)
    }

    var current: Text {
        let l = p.lines[p.line]
        let toks = l.text.split(separator: " ").map(String.init)
        var spokenTok = 0, n = 0
        for (i, t) in toks.enumerated() { if !norm(t).isEmpty { n += 1 }; if n <= p.word { spokenTok = i + 1 } }
        if p.word == 0 { spokenTok = 0 }
        let a = toks.prefix(spokenTok).joined(separator: " "), b = toks.dropFirst(spokenTok).joined(separator: " ")
        return Text(a + (a.isEmpty ? "" : " ")).foregroundColor(.white) + Text(b).foregroundColor(.white.opacity(0.55))
    }
}

extension Notification.Name {
    static let openControls = Notification.Name("np.openControls")
    static let closePrompter = Notification.Name("np.closePrompter")
}

struct NotchShape: Shape {
    func path(in r: CGRect) -> Path {
        let c: CGFloat = 26
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath(); return p
    }
}

// MARK: - Control window

struct ControlView: View {
    @ObservedObject var p: Prompter
    @State private var draft = ""
    @State private var edited = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Script").font(.headline)
                Spacer()
                Text(edited ? "Unsaved changes" : "\(p.lines.count) lines").font(.caption).foregroundColor(.secondary)
                Button("Paste & replace") {
                    if let s = NSPasteboard.general.string(forType: .string) { draft = s; p.pasteAsNew(s); edited = false }
                }
                Button("Open file…") { NotificationCenter.default.post(name: .openFile, object: nil) }
            }
            Text("Editing: \((p.path as NSString).abbreviatingWithTildeInPath)").font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
            TextEditor(text: $draft)
                .font(.system(size: 14, design: .rounded))
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .onChange(of: draft) { _, v in edited = v != p.text }
            HStack {
                Button("Use this text") { p.applyText(draft); edited = false }.keyboardShortcut(.return, modifiers: .command).disabled(!edited)
                Button("Revert") { draft = p.text; edited = false }.disabled(!edited)
                Spacer()
                Text("Tip: put // where you want a longer pause").font(.caption).foregroundColor(.secondary)
            }

            Divider()

            HStack(spacing: 10) {
                Button { p.restart() } label: { Image(systemName: "backward.end.fill") }
                Button { p.prev() } label: { Image(systemName: "chevron.left") }
                Button { p.toggle() } label: {
                    Label(p.playing ? "Pause" : "Play", systemImage: p.playing ? "pause.fill" : "play.fill").frame(width: 70)
                }.keyboardShortcut(.space, modifiers: [])
                Button { p.next() } label: { Image(systemName: "chevron.right") }
                Spacer()
                Picker("", selection: $p.mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).frame(width: 190)
            }
            Text(p.mode == .voice ? "Voice: scrolls as you speak. Pause by just stopping, it waits for you."
                                  : "Auto-scroll: moves at the speed below, pauses longer at //.")
                .font(.caption).foregroundColor(.secondary)

            row("Text size", value: "\(Int(p.fontSize)) pt") { Slider(value: $p.fontSize, in: 14...56, step: 1) }
            row("Speed", value: "\(Int(p.wpm)) wpm") { Slider(value: $p.wpm, in: 50...260, step: 5) }.opacity(p.mode == .auto ? 1 : 0.45)
            row("Width", value: "\(Int(p.width)) pt") { Slider(value: $p.width, in: 420...1100, step: 10) }
            row("Context", value: "\(Int(p.context)) lines") { Slider(value: $p.context, in: 0...8, step: 1) }

            HStack {
                Text("Line \(min(p.line + 1, max(p.lines.count, 1))) of \(p.lines.count)").font(.caption).foregroundColor(.secondary)
                Spacer()
                Text("Shortcuts anywhere: ⌃⌥Space play · ⌃⌥←→ line · ⌃⌥↑↓ size · ⌃⌥ +/− speed · ⌃⌥R restart · ⌃⌥H hide")
                    .font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(18)
        .frame(minWidth: 560, minHeight: 560)
        .onAppear { draft = p.text }
        .onReceive(p.$text) { t in if !edited { draft = t } }
    }

    func row<C: View>(_ label: String, value: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(label).frame(width: 70, alignment: .leading); c(); Text(value).monospacedDigit().frame(width: 64, alignment: .trailing) }
    }
}

extension Notification.Name { static let openFile = Notification.Name("np.openFile") }

// MARK: - App

final class Panel: NSPanel { override var canBecomeKey: Bool { false } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: Panel!
    var controls: NSWindow?
    var item: NSStatusItem!
    var p: Prompter!
    var hotkeys: [EventHotKeyRef?] = []
    var bag = Set<AnyCancellable>()
    var screen: NSScreen!
    var notchH: CGFloat = 32

    func applicationDidFinishLaunching(_ n: Notification) {
        // Default script: ~/Documents/Notch Prompter Script.md, created from the bundled sample on first launch.
        let def = NSString(string: "~/Documents/Notch Prompter Script.md").expandingTildeInPath
        if !FileManager.default.fileExists(atPath: def), let sample = Bundle.main.path(forResource: "sample-script", ofType: "md") {
            try? FileManager.default.copyItem(atPath: sample, toPath: def)
        }
        let saved = UserDefaults.standard.string(forKey: "script").flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        let path = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) ?? saved ?? def
        p = Prompter(path: path)

        screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main!
        notchH = max(screen.safeAreaInsets.top, 32)
        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: PromptView(p: p, notchH: notchH))
        host.sizingOptions = []
        panel.contentView = host
        layout()
        panel.orderFrontRegardless()
        // resize the notch panel whenever size/width change
        p.$fontSize.combineLatest(p.$width, p.$context).receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &bag)

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "🎙"
        let m = NSMenu()
        func add(_ t: String, _ s: Selector, _ k: String = "") { let i = NSMenuItem(title: t, action: s, keyEquivalent: k); i.target = self; m.addItem(i) }
        add("Controls & script…", #selector(showControls), ",")
        add("Play / pause   ⌃⌥Space", #selector(toggle))
        add("Show / hide prompter   ⌃⌥H", #selector(toggleVis))
        m.addItem(.separator())
        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self; login.state = SMAppService.mainApp.status == .enabled ? .on : .off; m.addItem(login)
        m.addItem(.separator()); add("Quit Notch Prompter", #selector(quit), "q")
        item.menu = m

        NotificationCenter.default.addObserver(self, selector: #selector(showControls), name: .openControls, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(closePrompter), name: .closePrompter, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(openFile), name: .openFile, object: nil)
        registerHotkeys()
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.p.reloadIfChanged() }
        if ProcessInfo.processInfo.environment["NP_SIM"] == "1" { p.simulate() }
        // Demo hooks for screenshots: NP_POS="line,word" freezes a spot; NP_DEMO=1 reads the script aloud (fake) for a GIF.
        if let pos = ProcessInfo.processInfo.environment["NP_POS"]?.split(separator: ",").compactMap({ Int($0) }), pos.count == 2 {
            p.line = pos[0]; p.word = pos[1]; p.playing = true
            p.heard = p.lines[p.line].words.prefix(p.word).suffix(5).joined(separator: " ")
        }
        if ProcessInfo.processInfo.environment["NP_TEST_CLOSE"] == "1" {   // same notification the ✕ button posts
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                print("before: visible=\(self.panel.isVisible) playing=\(self.p.playing)")
                NotificationCenter.default.post(name: .closePrompter, object: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    print("after ✕: visible=\(self.panel.isVisible) playing=\(self.p.playing)")
                    self.toggleVis(); print("after ⌃⌥H: visible=\(self.panel.isVisible)")
                }
            }
        }
        if ProcessInfo.processInfo.environment["NP_DEMO"] == "1" {
            p.playing = true
            var said: [String] = [], t = 0.6
            for l in p.lines { for w in l.words { t += 0.3; DispatchQueue.main.asyncAfter(deadline: .now() + t) { said.append(w); self.p.follow(said) } }; t += l.pauseAfter ? 0.9 : 0.4 }
        }
        if ProcessInfo.processInfo.environment["NP_CONTROLS"] == "1" { showControls() }
        if ProcessInfo.processInfo.environment["NP_LISTEN"] == "1" { p.mode = .voice; p.play() }
        if ProcessInfo.processInfo.environment["NP_AUTOPLAY"] == "1" { p.mode = .auto; p.play() }
    }

    func layout() {
        let fs = CGFloat(p.fontSize)
        let k = CGFloat(max(Int(p.context), 1))
        let small = fs * 0.58 * 1.25 + fs * 0.16
        let w = CGFloat(p.width), h = notchH + fs * 2.5 + fs * 0.16 + CGFloat(Int(p.context)) * small + k * small + 46
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h), display: true)
    }

    @objc func showControls() {
        if controls == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 620),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "Notch Prompter"; w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: ControlView(p: p))
            w.center(); controls = w
        }
        NSApp.activate(ignoringOtherApps: true)
        controls?.makeKeyAndOrderFront(nil)
    }
    @objc func toggle() { p.toggle() }
    /// ✕ on the notch: stop listening and get out of the way. Bring it back with ⌃⌥H or the 🎙 menu.
    @objc func closePrompter() { if p.playing { p.stop() }; panel.orderOut(nil) }
    @objc func toggleVis() { panel.isVisible ? panel.orderOut(nil) : panel.orderFrontRegardless() }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSSound.beep() }
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
    @objc func openFile() {
        let o = NSOpenPanel(); o.allowedContentTypes = [.plainText, .init(filenameExtension: "md")!]
        NSApp.activate(ignoringOtherApps: true)
        if o.runModal() == .OK, let u = o.url {
            UserDefaults.standard.set(u.path, forKey: "script"); p.path = u.path; p.line = 0; p.reload()
        }
    }

    // Global hotkeys via Carbon: work from any app, no Accessibility permission needed.
    func registerHotkeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, ud in
            var id = EventHotKeyID(); GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let d = Unmanaged<AppDelegate>.fromOpaque(ud!).takeUnretainedValue()
            DispatchQueue.main.async {
                switch id.id {
                case 1: d.p.toggle(); case 2: d.p.next(); case 3: d.p.prev(); case 4: d.p.restart(); case 5: d.toggleVis()
                case 6: d.p.bigger(); case 7: d.p.smaller(); case 8: d.p.faster(); case 9: d.p.slower(); case 10: d.showControls()
                default: break }
            }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let mods = UInt32(controlKey | optionKey)
        let keys = [(1, kVK_Space), (2, kVK_RightArrow), (3, kVK_LeftArrow), (4, kVK_ANSI_R), (5, kVK_ANSI_H),
                    (6, kVK_UpArrow), (7, kVK_DownArrow), (8, kVK_ANSI_Equal), (9, kVK_ANSI_Minus), (10, kVK_ANSI_Comma)]
        for (i, key) in keys {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), mods, EventHotKeyID(signature: OSType(0x4E505254), id: UInt32(i)), GetApplicationEventTarget(), 0, &ref)
            hotkeys.append(ref)
        }
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
