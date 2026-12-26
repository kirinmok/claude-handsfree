// Claude 免手持聽寫：碰一下右 Shift 開始一直聽，講完停 1.5 秒自動送出，再碰一下關掉
// 做法：替你按住右 Command（Claude 的聽寫鍵），講完放開、等字進對話框、按 Return
// 安全：只在 Claude 最前面、游標在打字框、而且真的有新的字時才按 Return，不會替你按任何權限按鈕
// 你一碰鍵盤滑鼠就放開 Command，3 秒沒動作才繼續聽。不錄音、不存檔，只看音量大小
import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio

setvbuf(stdout, nil, _IONBF, 0)

// ---------- 判斷（純邏輯，--selftest 會模擬） ----------
enum Act: Equatable { case down, up, enter, off }
struct Brain {
    enum S { case off, idle, hold, wait }
    var s = S.off
    var resumeAt = 0.0, since = 0.0, lastLoud = 0.0, loudTime = 0.0, lastT = 0.0, lastSpeech = 0.0
    var floor = 0.0015, before = 0, seen = 0, changedAt = -1.0, send = true
    var quiet = 1.5, minLoud = 0.004

    mutating func toggle(_ t: Double) -> [Act] {
        if s != .off { let a: [Act] = s == .hold ? [.up] : []; s = .off; return a }
        s = .idle; resumeAt = t; lastSpeech = t; return []
    }
    mutating func userTouched(_ t: Double) -> [Act] {
        if s == .off { return [] }
        let a: [Act] = s == .hold ? [.up] : []
        s = .idle; resumeAt = t + 3; return a
    }
    // box：打字框現在幾個字；讀不到或游標不在打字框＝nil
    mutating func tick(_ t: Double, level: Double, front: Bool, hush: Bool = false, box: () -> Int?) -> [Act] {
        let dt = min(0.2, t - lastT); lastT = t
        switch s {
        case .off: return []
        case .idle:
            if t - lastSpeech > 600 { s = .off; return [.off] }  // 10 分鐘沒講話就自己關
            if hush { resumeAt = max(resumeAt, t + 0.5); lastSpeech = t; return [] }  // 麥克風被靜音（例如電腦正在朗讀），等它講完
            guard t >= resumeAt, front, let n = box() else { return [] }
            before = n; since = t; lastLoud = t; loudTime = 0; s = .hold
            return [.down]
        case .hold:
            if !front { s = .idle; resumeAt = t + 0.5; return [.up] }
            let loud = level > max(minLoud, floor * 3)
            floor = min(0.02, floor + (level - floor) * (loud ? 0.0002 : 0.05))  // 講話時幾乎不動，不然長句會被當成背景聲
            if loud { loudTime += dt; lastLoud = t }
            let spoke = loudTime > 0.25
            if spoke { lastSpeech = t }
            if !spoke && t - lastLoud > 1 { loudTime = 0 }  // 敲一下桌子不算講話
            if hush && !spoke { s = .idle; resumeAt = t + 0.5; return [.up] }  // 換電腦講，先放手
            let done = spoke && (hush || t - lastLoud > quiet)
            if done || (spoke && t - since > 110) {  // Claude 一次最多聽 2 分鐘，太長先收字、下一段再送
                send = done; s = .wait; since = t; seen = before; changedAt = -1; return [.up]
            }
            if t - since > 100 { s = .idle; resumeAt = t + 0.6; return [.up] }
            return []
        case .wait:
            if !front { s = .idle; resumeAt = t + 0.5; return [] }
            if let n = box(), n != seen { seen = n; changedAt = t }
            if changedAt >= 0, seen > before, t - changedAt > 0.6 {
                s = .idle; resumeAt = t + 0.6; return send ? [.enter] : []
            }
            if t - since > 8 { s = .idle; resumeAt = t }
            return []
        }
    }
}

func selftest() {
    var bad = 0
    // 跑一段：levels(t) 給音量；放開 1 秒後字進框；回傳發生的事
    func run(_ sec: Double, touch: Double = -1, front: @escaping (Double) -> Bool = { _ in true }, hush: @escaping (Double) -> Bool = { _ in false }, box ok: Bool = true, text: Bool = true, _ lv: (Double) -> Double) -> [Act] {
        var b = Brain(), out: [Act] = [], chars = 0, upAt = -1.0, touched = false, spoke = false
        _ = b.toggle(0)
        var t = 0.0
        while t < sec {
            if upAt >= 0, t - upAt > 1 { if text && spoke { chars += 10 }; upAt = -1; spoke = false }
            if lv(t) > 0.007 { spoke = true }
            var a = b.tick(t, level: lv(t), front: front(t), hush: hush(t)) { ok ? chars : nil }
            if touch >= 0, t >= touch, !touched { touched = true; a += b.userTouched(t) }
            for x in a { out.append(x); if x == .up { upAt = t }; if x == .enter { chars = 0 } }
            t += 0.05
        }
        return out
    }
    func ok(_ n: String, _ c: Bool, _ x: [Act]) { print(c ? "OK" : "✘", n, c ? "" : "\(x)"); if !c { bad += 1 } }
    let talk = { (a: Double, b: Double) in { (t: Double) -> Double in t > a && t < b ? 0.08 : 0.0015 } }
    var r = run(8, talk(1, 3)); ok("講完停頓會送出一次，然後繼續聽", r == [.down, .up, .enter, .down], r)
    r = run(8) { t in (t > 1 && t < 2) || (t > 3 && t < 4) ? 0.08 : 0.0015 }; ok("中間停 1 秒不會切斷", r.filter { $0 == .enter }.count == 1, r)
    r = run(20, { _ in 0.0015 }); ok("沒講話不送", r == [.down], r)
    r = run(20) { t in t > 1 && t < 1.1 ? 0.3 : 0.0015 }; ok("敲一下桌子不送", r == [.down], r)
    r = run(12, text: false, talk(1, 3)); ok("字沒進來不按送出", !r.contains(.enter), r)
    r = run(8, box: false, talk(1, 3)); ok("游標不在打字框，什麼都不按", r.isEmpty, r)
    r = run(4, touch: 2, talk(1, 3)); ok("一碰鍵盤就放開、不送出", r == [.down, .up], r)
    r = run(8, front: { $0 < 2 }, talk(1, 3)); ok("切到別的 App 就放開、不送出", r == [.down, .up], r)
    r = run(125, talk(1, 130)); ok("講超過 2 分鐘會先收一次、不送", r.prefix(3) == [.down, .up, .down] && !r.contains(.enter), r)
    r = run(1000, { _ in 0.003 }); ok("10 分鐘沒講話自己關", r.last == .off, r)
    r = run(8) { t in t > 1 && t < 3 ? 0.009 : 0.0015 }; ok("小聲講也會送", r == [.down, .up, .enter, .down], r)
    r = run(9) { t in t > 1 && t < 3 ? 0.05 : 0.004 }; ok("背景有電扇聲也會送", r.contains(.enter), r)
    r = run(8, hush: { $0 > 2 && $0 < 5 }) { _ in 0.0015 }; ok("電腦朗讀時放手，講完再聽", r == [.down, .up, .down], r)
    r = run(8, hush: { $0 > 3 && $0 < 6 }, talk(1, 2.9)); ok("電腦插話時，你講完的那句照樣送出", r == [.down, .up, .enter, .down], r)
    print(bad == 0 ? "✔ 全部通過" : "✘ \(bad) 項沒過"); exit(bad == 0 ? 0 : 1)
}
if CommandLine.arguments.contains("--selftest") { selftest() }

// ---------- 按鍵與打字框 ----------
let mine: Int64 = 0x584B  // 自己按的鍵做記號，才分得出是不是使用者按的
func post(_ key: CGKeyCode, _ down: Bool, flags: CGEventFlags, modifier: Bool = false) {
    guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: key, keyDown: down) else { return }
    if modifier { e.type = .flagsChanged }
    e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: mine); e.post(tap: .cghidEventTap)
}
var held = false
func command(_ down: Bool) {
    held = down
    post(54, down, flags: down ? CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10) : [], modifier: true)
}
func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
}
func claude() -> NSRunningApplication? {
    guard let a = NSWorkspace.shared.frontmostApplication, a.bundleIdentifier == "com.anthropic.claudefordesktop" else { return nil }
    return a
}
var axReady: pid_t = 0
func boxChars() -> Int? {
    guard let app = claude() else { return nil }
    let a = AXUIElementCreateApplication(app.processIdentifier)
    if axReady != app.processIdentifier {
        AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue); axReady = app.processIdentifier
    }
    guard let f = attr(a, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
    let e = f as! AXUIElement
    guard let role = attr(e, kAXRoleAttribute) as? String, role == kAXTextAreaRole || role == kAXTextFieldRole else { return nil }
    return (attr(e, kAXValueAttribute) as? String ?? "").count
}

// 如果你有朗讀回覆的程式，請它朗讀時把麥克風音量調到 0，講完調回來 → 用這個知道輪到誰
func micMuted() -> Bool {
    var dev = AudioObjectID(0), n = UInt32(MemoryLayout<AudioObjectID>.size)
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &dev) == noErr else { return false }
    for el: UInt32 in [0, 1] {
        var v = Float32(0), m = UInt32(MemoryLayout<Float32>.size)
        var b = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioObjectPropertyScopeInput, mElement: el)
        if AudioObjectGetPropertyData(dev, &b, 0, nil, &m, &v) == noErr { return v < 0.01 }
    }
    return false  // 讀不到就當作沒有靜音
}

// ---------- 主程式 ----------
final class App: NSObject, NSApplicationDelegate {
    var brain = Brain(), level = 0.0, boxAt = -1.0, boxVal: Int?, shiftAt = -1.0, tap: CFMachPort?, lastWarn = "", peak = 0.0, meterAt = 0.0, hush = false, hushAt = 0.0
    let engine = AVAudioEngine(), item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func say(_ s: String) { if s != lastWarn { lastWarn = s; print(s) } }

    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.target = self; item.button?.action = #selector(flip)
        let mask = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, type, e, _ in me.onEvent(type, e) }, userInfo: nil)
        guard let tap else { print("✘ 沒有「輔助使用」權限，開不起來"); exit(1) }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async {
            guard ok else { print("✘ 沒有麥克風權限"); exit(1) }
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: self.engine, queue: .main) { _ in
                if self.brain.s != .off { self.mic(false); self.mic(true) }  // 換麥克風（例如接上耳機）
            }
            Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in self.tick() }
            self.draw(); print("✔ 準備好了：碰一下「右 Shift」開始，再碰一下關掉。結束程式按 Control＋C")
        } }
    }
    func mic(_ on: Bool) {
        engine.inputNode.removeTap(onBus: 0); engine.stop(); level = 0
        guard on else { return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buf, _ in
            guard let p = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += p[i] * p[i] }
            let v = Double((sum / Float(buf.frameLength)).squareRoot())
            DispatchQueue.main.async { self.level = v }
        }
        do { try engine.start() } catch { print("✘ 麥克風開不起來：\(error.localizedDescription)") }
    }
    func draw() {
        item.button?.title = brain.s == .off ? "🎙️關" : brain.s == .hold ? "🔴在聽" : hush ? "🔵輪到電腦" : "🟡等一下"
    }
    func run(_ acts: [Act]) {
        for a in acts {
            switch a {
            case .down: command(true); say("🔴 在聽")
            case .up:
                command(false)
                print(String(format: "   （這段最大聲 %.4f，背景 %.4f，講話 %.1f 秒）", peak, brain.floor, brain.loudTime)); peak = 0; lastWarn = ""
            case .enter: post(36, true, flags: []); post(36, false, flags: []); say("✔ 送出")
            case .off: mic(false); say("🎙️ 10 分鐘沒講話，先關掉")
            }
        }
        draw()
    }
    @objc func flip() {
        let acts = brain.toggle(now()); mic(brain.s != .off)
        say(brain.s == .off ? "🎙️ 關掉了" : "🟡 打開了"); run(acts)
    }
    func tick() {
        let t = now(), front = claude() != nil
        let was = brain.s
        peak = max(peak, level)
        if was == .hold, t - meterAt > 0.3 {  // 選單列的音量格：看得到它有沒有聽到你
            meterAt = t
            let n = level < 0.002 ? 0 : min(5, 1 + Int(log2(level / 0.002)))
            item.button?.title = "🔴在聽" + String(repeating: "▮", count: n) + String(repeating: "▯", count: 5 - n)
        }
        if t - hushAt > 0.1 {
            hushAt = t; let h = micMuted()
            if h != hush { hush = h; if brain.s != .off { say(h ? "🔵 麥克風靜音中，先放手" : "🔵 換你講") } }
        }
        run(brain.tick(t, level: level, front: front, hush: hush) {
            if t - self.boxAt > 0.2 { self.boxAt = t; self.boxVal = boxChars() }
            return self.boxVal
        })
        if brain.s == .idle, !hush, t > brain.resumeAt + 1.5 { say(front ? "🟡 請點一下 Claude 的對話框" : "🟡 切到別的 App，先不聽") }
        if was == .wait, brain.s == .idle, brain.changedAt < 0 { say("⚠️ 有聽到聲音，但字沒有進來") }
    }
    func onEvent(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return Unmanaged.passUnretained(e) }
        if e.getIntegerValueField(.eventSourceUserData) == mine { return Unmanaged.passUnretained(e) }
        let key = e.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged && key == 60 {  // 右 Shift：按下到放開 0.35 秒內、中間沒按別的，才算「碰一下」
            if e.flags.contains(.maskShift) { shiftAt = now() }
            else if shiftAt >= 0, now() - shiftAt < 0.35 { shiftAt = -1; DispatchQueue.main.async { self.flip() } }
            return Unmanaged.passUnretained(e)
        }
        shiftAt = -1
        if type != .flagsChanged && held {  // 我正按著 Command，你打的字不可以變成快速鍵（例如 Q 變成結束）
            e.flags = CGEventFlags(rawValue: e.flags.rawValue & ~(CGEventFlags.maskCommand.rawValue | 0x10))
        }
        let acts = brain.userTouched(now())
        if !acts.isEmpty { run(acts) }
        return Unmanaged.passUnretained(e)
    }
}
func bye(_ s: Int32) { if held { command(false) }; exit(0) }  // 不管怎麼結束都放開 Command
for s in [SIGINT, SIGTERM, SIGHUP] { signal(s, bye) }
guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) else {
    print("✘ 還沒有「輔助使用」權限，允許之後再跑一次"); exit(1)
}
let me = App()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = me
NSApplication.shared.run()
