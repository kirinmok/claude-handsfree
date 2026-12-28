// claude-handsfree: tap right Shift, talk, pause, sent. Hands-free dictation for the Claude desktop app (macOS).
// 碰一下右 Shift 開始聽，講完停一下自動送出，再碰一下關掉。
//
// How: holds right Command (Claude's dictation key) for you, lets go when you pause, waits for the text, presses Return.
// 做法：替你按住右 Command（Claude 的聽寫鍵），你停下來就放開，等字進對話框再按 Return。
// Works where you tapped: click a text box in any app, tap, and it types and sends there. Go elsewhere and it pauses.
// 在哪裡碰就在哪裡聽：哪個 App 的打字框都行，講完就送出；你切走它就停。
// Safety: presses Return only when that same place is frontmost, a text box is focused and new text has arrived.
// 安全：只在同一個地方最前面、游標在打字框、真的有新的字時才按 Return。不錄音、不連網，只看音量大小；只在這台 Mac 存設定和碰過的地方。
import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio
import ServiceManagement

setvbuf(stdout, nil, _IONBF, 0)

// ---------- 設定 Options ----------
// --pause 2.5  停幾秒算講完 seconds of silence before sending
// --turns      電腦朗讀時先不聽，朗讀完換你（朗讀程式要在朗讀時把麥克風音量調到 0）
//              stay quiet while your text-to-speech is speaking (it must set mic volume to 0 while speaking)
// --on         一打開就開始聽 start listening right away
// --login-on   （App）設成開機自動待命 open at login, waiting quietly
// --debug      印出每一段的音量 print levels
let turnsByDefault = false
let args = CommandLine.arguments
let appName = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "Handsfree for Claude"
let isApp = Bundle.main.bundlePath.hasSuffix(".app")  // 點兩下開的 App，還是終端機開的
let saved = UserDefaults.standard  // App 選單裡選的，下次打開還在
let turns = (saved.object(forKey: "turns") as? Bool ?? turnsByDefault) || args.contains("--turns") || (isApp && saved.bool(forKey: "turns"))
let pause: Double = {
    if isApp, (0.8...10).contains(saved.double(forKey: "pause")) { return saved.double(forKey: "pause") }
    guard let i = args.firstIndex(of: "--pause") else { return 2.5 }
    guard i + 1 < args.count, let v = Double(args[i + 1]), (0.8...10).contains(v) else { print("--pause 0.8 ~ 10"); exit(2) }
    return v
}()
let zh = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
// 開機自動開的（系統說的；或已設成開機待命、而且開機不到 3 分鐘）就只待命
func startsQuiet(byLogin: Bool, loginOn: Bool, uptime: Double) -> Bool { byLogin || (loginOn && uptime < 180) }
func secondsSinceBoot() -> Double {
    var t = timeval(), n = MemoryLayout<timeval>.size
    guard sysctlbyname("kern.boottime", &t, &n, nil, 0) == 0 else { return .infinity }
    return Date().timeIntervalSince1970 - Double(t.tv_sec)
}
func L(_ en: String, _ tw: String) -> String { zh ? tw : en }
@discardableResult func popup(_ title: String, _ text: String, _ buttons: [String]) -> Bool {  // 按第一個按鈕＝true
    let a = NSAlert(); a.messageText = title; a.informativeText = text; buttons.forEach { a.addButton(withTitle: $0) }
    NSApp.activate(ignoringOtherApps: true)
    return a.runModal() == .alertFirstButtonReturn
}
func fail(_ s: String) -> Never { if isApp { popup("Handsfree", s, [L("Quit", "結束")]) } else { print(s) }; exit(1) }

// ---------- 判斷（純邏輯，--selftest 會模擬） ----------
enum Act: Equatable { case down, up, enter, off }
func blank(_ s: String) -> Bool { !s.contains { !$0.isWhitespace } }
struct Brain {
    enum S { case off, idle, hold, wait, rest }  // rest＝已送出，等電腦回完話（--turns）
    var s = S.off
    var resumeAt = 0.0, since = 0.0, lastLoud = 0.0, loudTime = 0.0, lastT = 0.0, lastSpeech = 0.0
    var floor = 0.0015, before = "", seen = "", changedAt = -1.0, send = true
    var quiet = 2.5, turns = true, typed = false, heard = false, minLoud = 0.004
    var owed = false, carry = false, waitLoud = 0.0, owedAt = -100.0, late = false  // owed＝有一句講完了，字還沒到（或你點了同一個框），到了要送

    mutating func toggle(_ t: Double) -> [Act] {
        if s == .rest { s = .idle; resumeAt = t; lastSpeech = t; return [] }  // 等不及想先講：碰一下就聽
        owed = false; carry = false
        if s != .off { let a: [Act] = s == .hold ? [.up] : []; s = .off; return a }
        s = .idle; resumeAt = t; lastSpeech = t; return []
    }
    mutating func userTouched(_ t: Double, click: Bool = false, inBox: Bool = false) -> [Act] {
        if s == .off || s == .rest { return [] }
        let a: [Act] = s == .hold ? [.up] : []
        owed = inBox && (owed || carry || s == .hold && loudTime > 0.25 || s == .wait && send); carry = false; if owed { owedAt = t }
        s = .idle; resumeAt = t + (click ? 0.8 : 3); return a  // 點滑鼠多半是要回來講話，不用等 3 秒
    }
    // 按住了，但 Claude 沒有在聽：放手，等一下再按一次；一直不行就慢慢試
    mutating func missed(_ t: Double, tries: Int, dropped: Bool = false) -> [Act] {
        guard s == .hold else { return [] }
        if dropped, loudTime > 0.25 { owed = true; owedAt = t } else { owed = carry }  // 你已經講了，是 Claude 先收工：字晚點會到，到了要送
        s = .idle; resumeAt = t + (dropped && tries < 3 ? 0.2 : tries < 3 ? 0.6 : 4); return [.up]
    }
    // 上一句欠著沒送，但已經不是同一個打字框（或太久了）：不算數，免得送錯人
    mutating func forget(_ t: Double, box: String?) -> [Act] {
        guard owed || carry else { return [] }
        owed = false; carry = false
        if s == .hold { before = box ?? ""; loudTime = 0; lastLoud = t }
        if s == .wait { s = .idle; resumeAt = t + 0.5 }
        return []
    }
    // Claude 在別的 App 裡是用模擬按鍵把字打進去的：不是使用者碰鍵盤，是字到了
    mutating func claudeTyped(_ t: Double) { if s == .wait { typed = true; changedAt = t } }
    // box：打字框現在的字（有些網站空的時候會放灰色提示字，所以看「有沒有變」，不看變長多少）；讀不到或游標不在打字框＝nil
    mutating func tick(_ t: Double, level: Double, front: Bool, hush: Bool = false, box: () -> String?) -> [Act] {
        let dt = min(0.2, t - lastT); lastT = t
        switch s {
        case .off: return []
        case .idle:
            if t - lastSpeech > 600 { s = .off; return [.off] }  // 10 分鐘沒講話就自己關
            if hush { resumeAt = max(resumeAt, t + 0.05); lastSpeech = t; return [] }  // 電腦在朗讀，等它講完
            if !front { owed = false }
            guard t >= resumeAt, front, let n = box() else { return [] }
            carry = owed; owed = false
            if !carry { before = n }  // 點之前那句的字可能已經進來了，要跟更早的比
            since = t; lastLoud = t; loudTime = 0; s = .hold
            return [.down]
        case .hold:
            if !front { carry = false; s = .idle; resumeAt = t + 0.5; return [.up] }
            if let n = box() {
                if carry {
                    if loudTime == 0, !blank(n), n != before {  // 上一句的字晚到了：現在送
                        s = .wait; since = t; seen = before; changedAt = -1; typed = false; send = true; late = false; loudTime = 1; return [.up]
                    }
                    if loudTime == 0, t - since > 10 { carry = false }
                } else if loudTime == 0 || n.count < before.count { before = n }  // 剛送出時框裡可能還是舊字，等它清空再當起點
            }
            let loud = level > max(minLoud, floor * 3)
            floor = min(0.02, floor + (level - floor) * (loud ? 0.0002 : 0.05))  // 講話時幾乎不動，不然長句會被當成背景聲
            if loud { loudTime += dt; lastLoud = t }
            let spoke = loudTime > 0.25
            if spoke { lastSpeech = t }
            if !spoke && t - lastLoud > 1 { loudTime = 0 }  // 敲一下桌子不算講話
            if hush && !spoke { s = .idle; resumeAt = t + 0.5; return [.up] }  // 換電腦講，先放手
            let done = spoke && (hush || t - lastLoud > quiet)
            if done || (spoke && t - since > 110) {  // Claude 一次最多聽 2 分鐘，太長先收字、下一段再送
                late = false; seen = before
                if carry, let n = box(), !blank(n), n != before { seen = n; late = true }  // 上一句剛到，這一句還沒：等齊了一起送
                send = done; s = .wait; since = t; changedAt = -1; typed = false; waitLoud = 0; return [.up]
            }
            if !spoke, t - since > 100 { s = .idle; resumeAt = t + 0.6; return [.up] }
            return []
        case .rest:
            if hush { heard = true; since = t }
            else if heard, t - since > 0.1 { s = .idle; resumeAt = t; lastSpeech = t }  // 它一講完就換你
            else if !heard, t - since > 0.3 { s = .idle; resumeAt = t; lastSpeech = t }  // 還在忙、沒開口：先讓你講，等它開口再放手
            return []
        case .wait:
            if !front { s = .idle; resumeAt = t + 0.5; return [] }
            let n = box()  // 讀不到（游標跑掉、密碼框）就不送
            if let n, blank(n), !blank(before), changedAt < 0 { before = n; seen = n }  // 上一句現在才清空，不是新的字
            if let n, n != seen { seen = n; changedAt = t }
            if late, changedAt < 0, t - since > 2.5 { changedAt = t - 1 }  // 等不到第二句，先送已經到的
            if n != nil, changedAt >= 0, (typed || (!blank(seen) && seen != before)), t - changedAt > 0.35 {
                if send && turns { s = .rest; heard = false; since = t; return [.enter] }
                s = .idle; resumeAt = t + 0.3; return send ? [.enter] : []
            }
            // 一直沒有字：剛剛可能只是咳一下。等太久你下一句會被吃掉，所以短的只等 3 秒；你又開口了就馬上聽
            waitLoud = level > max(minLoud, floor * 3) ? waitLoud + dt : max(0, waitLoud - dt)
            let limit = loudTime < 1 ? 3.0 : 8.0
            if changedAt < 0, t - since > limit || (t - since > 2 && waitLoud > 0.2) { owed = send && loudTime >= 0.5; owedAt = t; s = .idle; resumeAt = t }
            else if t - since > 8 { s = .idle; resumeAt = t }
            return []
        }
    }
}

// macOS 說攔截停了：權限還在、又不是一直停，才接回去。權限沒了還硬接，整台電腦的鍵盤滑鼠會卡住
struct Guard {
    var offs: [Double] = []
    mutating func reopen(_ t: Double, trusted: Bool) -> Bool {
        offs = offs.filter { t - $0 < 10 } + [t]
        return trusted && offs.count <= 3
    }
}
// 麥克風 1.5 秒沒有聲音進來（開失敗、換耳機後斷掉）就重開；一直不行就越試越慢，最慢 5 秒一次
struct MicWatch {
    var heard = 0.0, tried = 0.0, fails = 0
    mutating func opened(_ t: Double) { heard = t; tried = t; fails = 0 }
    mutating func sound(_ t: Double) { heard = t; if t - tried > 1 { fails = 0 } }
    mutating func again(_ t: Double) -> Bool {
        guard t - max(heard, tried) > min(1.5 + Double(fails), 5) else { return false }
        tried = t; fails += 1; return true
    }
}
func selftest() {
    var bad = 0
    // 跑一段：levels(t) 給音量；放開 1 秒後字進框；回傳發生的事
    func run(_ sec: Double, turns: Bool = true, touch: Double = -1, front: @escaping (Double) -> Bool = { _ in true }, hush: @escaping (Double) -> Bool = { $0 > 9 && $0 < 11 }, box ok: Bool = true, text: Bool = true, hint: String = "", typing: Double = -1, boxUntil: Double = .infinity, _ lv: (Double) -> Double) -> [Act] {
        var b = Brain(); b.turns = turns
        var out: [Act] = [], chars = 0, upAt = -1.0, touched = false, spoke = false
        _ = b.toggle(0)
        var t = 0.0
        while t < sec {
            if upAt >= 0, t - upAt > 1 { if text && spoke { chars += 10 }; upAt = -1; spoke = false }
            if lv(t) > 0.007 { spoke = true }
            var a = b.tick(t, level: lv(t), front: front(t), hush: hush(t)) { ok && t < boxUntil ? (chars == 0 ? hint : String(repeating: "x", count: chars)) : nil }
            if typing >= 0, t >= typing, t < typing + 0.5 { b.claudeTyped(t) }
            if touch >= 0, t >= touch, !touched { touched = true; a += b.userTouched(t) }
            for x in a { out.append(x); if x == .up { upAt = t }; if x == .enter { chars = 0 } }
            t += 0.05
        }
        return out
    }
    func ok(_ n: String, _ c: Bool, _ x: [Act]) { print(c ? "OK" : "✘", n, c ? "" : "\(x)"); if !c { bad += 1 } }
    ok(L("opened at login: waits, does not listen", "開機自動開的：只待命，不聽"), startsQuiet(byLogin: true, loginOn: true, uptime: 9999) && startsQuiet(byLogin: false, loginOn: true, uptime: 40), [])
    ok(L("opened by hand: listens right away", "自己點開的：馬上聽"), !startsQuiet(byLogin: false, loginOn: true, uptime: 9999) && !startsQuiet(byLogin: false, loginOn: false, uptime: 40), [])
    for (click, wait) in [(true, 1.0), (false, 3.2)] {
        var b = Brain(); _ = b.toggle(0); _ = b.userTouched(0, click: click)
        var t = 0.0, at = -1.0
        while t < 5, at < 0 { if b.tick(t, level: 0, front: true, box: { "" }).contains(.down) { at = t }; t += 0.05 }
        ok(click ? L("clicking back listens within a second", "點一下滑鼠，一秒內就聽") : L("typing waits 3 seconds", "打字後等 3 秒"), at >= 0 && at <= wait && (click || at >= 2.9), [])
    }
    let talk = { (a: Double, b: Double) in { (t: Double) -> Double in t > a && t < b ? 0.08 : 0.0015 } }
    let rk = run(8.2, hush: { _ in false }, text: false, typing: 6, talk(1, 3)); ok(L("Claude typing into another app counts as text", "Claude 在別的 App 打字，打完就送"), rk.starts(with: [.down, .up, .enter]), rk)
    let rg = run(12, hush: { _ in false }, text: false, typing: 6, boxUntil: 5.6, talk(1, 3)); ok(L("cursor left the text box: no Return", "游標不在打字框就不送"), !rg.contains(.enter), rg)
    let rh = run(8, hush: { _ in false }, hint: String(repeating: "h", count: 40), talk(1, 3)); ok(L("grey hint text in an empty box still sends", "空框裡有灰色提示字，照樣送出"), rh.starts(with: [.down, .up, .enter]), rh)
    var r = run(8, talk(1, 3)); ok(L("--turns: listens again right after sending", "--turns：送出後馬上再聽"), r == [.down, .up, .enter, .down], r)
    r = run(14, hush: { $0 > 7.5 && $0 < 10 }, talk(1, 3)); ok(L("--turns: listens again after the reply is read out", "--turns：朗讀完才再聽"), r == [.down, .up, .enter, .down, .up, .down], r)
    r = run(20, hush: { $0 > 16 && $0 < 18 }, talk(1, 3)); ok(L("--turns: you can keep talking while it is busy", "--turns：它在忙的時候麥克風還是你的，它開口才放手"), r == [.down, .up, .enter, .down, .up, .down], r)
    r = run(11) { t in (t > 1 && t < 2) || (t > 4 && t < 5) ? 0.08 : 0.0015 }; ok(L("a 2 s pause does not cut you off", "中間停 2 秒不會切斷"), r.filter { $0 == .enter }.count == 1, r)
    r = run(20, hush: { _ in false }, { _ in 0.0015 }); ok(L("silence sends nothing", "沒講話不送"), r == [.down], r)
    r = run(20, hush: { _ in false }) { t in t > 1 && t < 1.1 ? 0.3 : 0.0015 }; ok(L("a knock sends nothing", "敲一下桌子不送"), r == [.down], r)
    r = run(12, text: false, talk(1, 3)); ok(L("no text, no Return", "字沒進來不按送出"), !r.contains(.enter), r)
    r = run(8, box: false, talk(1, 3)); ok(L("no text box, no keys", "游標不在打字框，什麼都不按"), r.isEmpty, r)
    r = run(4, touch: 2, talk(1, 3)); ok(L("typing lets go without sending", "一碰鍵盤就放開、不送出"), r == [.down, .up], r)
    r = run(8, front: { $0 < 2 }, talk(1, 3)); ok(L("switching apps lets go without sending", "切到別的 App 就放開、不送出"), r == [.down, .up], r)
    r = run(125, hush: { _ in false }, talk(1, 130)); ok(L("over 2 minutes: collects text without sending", "講超過 2 分鐘會先收一次、不送"), r.prefix(3) == [.down, .up, .down] && !r.contains(.enter), r)
    r = run(1000, hush: { _ in false }, { _ in 0.003 }); ok(L("turns off after 10 quiet minutes", "10 分鐘沒講話自己關"), r.last == .off, r)
    r = run(14, hush: { $0 > 7.5 && $0 < 10 }) { t in t > 1 && t < 3 ? 0.009 : 0.0015 }; ok(L("quiet speech is sent", "小聲講也會送"), r == [.down, .up, .enter, .down, .up, .down], r)
    r = run(9) { t in t > 1 && t < 3 ? 0.05 : 0.004 }; ok(L("works with fan noise", "背景有電扇聲也會送"), r.contains(.enter), r)
    r = run(8, hush: { $0 > 2 && $0 < 5 }) { _ in 0.0015 }; ok(L("lets go while the computer speaks", "電腦朗讀時放手，講完再聽"), r == [.down, .up, .down], r)
    r = run(12, hush: { $0 > 3 && $0 < 6 }, talk(1, 2.9)); ok(L("your sentence is still sent if the computer cuts in", "電腦插話時，你講完的那句照樣送出"), r.prefix(3) == [.down, .up, .enter], r)
    r = run(8.9, turns: false, talk(1, 3)); ok(L("default: keeps listening after sending", "預設：送出後繼續聽"), r == [.down, .up, .enter, .down], r)
    ok(L("red only when Claude is really listening", "Claude 真的在聽才亮紅燈"), ear(mic: true, held: 0.4, known: false) == .red && ear(mic: true, held: 0.1, known: false) == .wait && ear(mic: false, held: 1, known: true) == .wait && ear(mic: false, held: 3.1, known: true) == .again, [])
    ok(L("can't see its microphone: works as before", "看不到它的麥克風時，照舊能用"), ear(mic: nil, held: 0.8, known: false) == .red && ear(mic: false, held: 3.1, known: false) == .red, [])
    var m = Brain(); _ = m.toggle(0); var ma = m.tick(0.1, level: 0, front: true, box: { "" }); ma += m.missed(3.2, tries: 1)
    var mt = 3.25; while mt < 5 { ma += m.tick(mt, level: 0, front: true, box: { "" }); mt += 0.05 }
    ok(L("not listening: lets go and tries again", "沒在聽就放手再試一次"), ma == [.down, .up, .down], ma)
    // 講到一半點滑鼠：點在同一個框裡，那句照樣送；點別的地方就不送
    for same in [true, false] {
        var b = Brain(); _ = b.toggle(0); var o: [Act] = [], c = 0, x = 0.0, hit = false
        while x < 12 {
            if x > 3.5 { c = 10 }
            o += b.tick(x, level: talk(1, 3)(x), front: true, box: { String(repeating: "x", count: c) })
            if x >= 3, !hit { hit = true; o += b.userTouched(x, click: true, inBox: same) }
            x += 0.05
        }
        ok(same ? L("clicking inside the box still sends", "點同一個打字框，那句照樣送出") : L("clicking elsewhere does not send", "點別的地方就不送"), o.contains(.enter) == same, o)
    }
    // 送出後 0.5 秒內要再聽；送出那一刻框裡還是舊字，也不能多按一次送出
    var n = Brain(); _ = n.toggle(0); var nt = 0.0, sent = -1.0, back = -1.0, enters = 0
    while nt < 20 {
        let bx = sent < 0 ? (nt > 6 ? "old text" : "") : nt < sent + 0.8 ? "old text" : nt < sent + 9 ? "\n" : "new text"
        let lv = nt > 1 && nt < 3 || sent > 0 && nt > sent + 1 && nt < sent + 4 ? 0.08 : 0.0015
        for a in n.tick(nt, level: lv, front: true, box: { bx }) { if a == .enter { enters += 1; if sent < 0 { sent = nt } }; if a == .down, sent > 0, back < 0 { back = nt } }
        nt += 0.05
    }
    ok(L("listens again within half a second after sending", "送出後半秒內就再聽"), back > 0 && back - sent < 0.5, [])
    ok(L("box clearing late does not cause an extra Return", "框比較慢清空，也不會多按一次送出"), enters == 2, [])
    // 字剛進來、還沒送出時連點三下同一個框：照樣送，而且只送一次
    var k = Brain(); _ = k.toggle(0); var kt = 0.0, ko: [Act] = [], clicks = [6.55, 7.0, 7.5]
    while kt < 16 {
        let bx = ko.contains(.enter) ? "" : kt > 6.5 ? "hello" : ""
        ko += k.tick(kt, level: talk(1, 3)(kt), front: true, box: { bx })
        if let c = clicks.first, kt >= c { clicks.removeFirst(); ko += k.userTouched(kt, click: true, inBox: true) }
        kt += 0.05
    }
    ok(L("clicking the box several times: still sent, once", "字進來後連點好幾下：照樣送，只送一次"), ko.filter { $0 == .enter }.count == 1, ko)
    for leave in [true, false] {
        var b = Brain(); _ = b.toggle(0); var o: [Act] = [], x = 0.0, hit = false, gone = false
        while x < 12 {
            o += b.tick(x, level: talk(1, 3)(x), front: true, box: { x > 3.5 ? "yyyyyyyyyy" : "" })
            if x >= 3, !hit { hit = true; o += b.userTouched(x, click: true, inBox: true) }
            if leave, x >= 4, !gone { gone = true; o += b.forget(x, box: "yyyyyyyyyy") }
            x += 0.05
        }
        ok(leave ? L("moved to another text box: the old sentence is not sent", "換到別的打字框，舊的那句不送") : L("stayed in the same box: sent once", "還在同一個框：送一次"), o.filter { $0 == .enter }.count == (leave ? 0 : 1), o)
    }
    // 字很晚才到：不用再補講，到了就送；到的時候你正在講下一句，兩句都要送到；連講兩次一樣的話也都要送
    func story(_ sec: Double, _ lv: @escaping (Double) -> Double, _ arrive: [(Double, String)], clearAfter: Double = 0.2) -> (Int, String, [Act]) {
        var b = Brain(); _ = b.toggle(0); var x = 0.0, bx = "", clearAt = -1.0, c = 0, o: [Act] = [], left = arrive
        while x < sec {
            if clearAt >= 0, x >= clearAt { bx = ""; clearAt = -1 }
            if let f = left.first, x >= f.0 { bx += f.1; left.removeFirst() }
            for a in b.tick(x, level: lv(x), front: true, box: { bx }) { o.append(a); if a == .enter { c += 1; clearAt = x + clearAfter } }
            x += 0.05
        }
        return (c, bx, o)
    }
    let two = { (a: Double, b: Double, c: Double, d: Double) in { (t: Double) -> Double in (t > a && t < b) || (t > c && t < d) ? 0.08 : 0.0015 } }
    var st = story(30, talk(1, 3), [(16, "late")]); ok(L("text that arrives late is sent without talking again", "字很晚才到，不用再講話也會送"), st.0 == 1 && st.1.isEmpty, st.2)
    st = story(40, two(1, 3, 14.5, 18), [(16, "one"), (22, "two")]); ok(L("late text while you talk again: nothing is left behind", "字晚到、你又在講下一句：兩句都送出"), st.0 >= 1 && st.1.isEmpty, st.2)
    st = story(40, two(1, 3, 9, 11), [(6.5, "same"), (14.5, "same")]); ok(L("saying the same thing twice sends twice", "一樣的話講兩次，兩次都送"), st.0 == 2 && st.1.isEmpty, st.2)
    st = story(40, two(1, 3, 8, 11), [(6.5, "a"), (14.5, "b")], clearAfter: 4); ok(L("box clearing 4 s late: still one Return each", "框慢 4 秒才清空，也是一句送一次"), st.0 == 2, st.2)
    st = story(116, talk(1, 105), [(108.5, "long")]); ok(L("a 105 s sentence is sent", "連續講 105 秒也會送"), st.0 == 1, st.2)
    // 咳一下之後，下一句不能被吃掉
    var q = Brain(); _ = q.toggle(0); var qt = 0.0, ups = -1.0, again = -1.0
    while qt < 14 { for a in q.tick(qt, level: talk(1, 1.5)(qt), front: true, box: { "" }) { if a == .up, ups < 0 { ups = qt }; if a == .down, ups >= 0, again < 0 { again = qt } }; qt += 0.05 }
    ok(L("after a cough it listens again within 3 seconds", "咳一下之後，3 秒內就再聽"), ups > 0 && again > 0 && again - ups < 3.3, [])
    var z = Brain(); _ = z.toggle(0); var zt = 0.0, zu = -1.0, zd = -1.0
    while zt < 16 { let lv = talk(1, 3)(zt) > 0.01 || zt > 6 ? 0.08 : 0.0015; for a in z.tick(zt, level: lv, front: true, box: { "" }) { if a == .up, zu < 0 { zu = zt }; if a == .down, zu >= 0, zd < 0 { zd = zt } }; zt += 0.05 }
    ok(L("talking again while waiting: listens right away", "等字的時候你又開口，馬上再聽"), zd > 0 && zd - zu < 2.5, [])
    // Claude 自己先收工：講過的那句，字晚到也要送；沒講話就不送
    func dropped(speak: Bool) -> [Act] {
        var b = Brain(), out = b.toggle(0), t = 0.0, box = "", hit = false
        while t < 14 {
            if t >= 3.6, !hit { hit = true; out += b.missed(t, tries: 1, dropped: true) }
            if t >= 4.8, speak, !out.contains(.enter) { box = "可以動" }
            let a = b.tick(t, level: speak ? talk(1, 2.6)(t) : 0.0015, front: true, box: { box }); out += a
            if a.contains(.enter) { box = "" }
            t += 0.05
        }
        return out
    }
    var dr = dropped(speak: true); ok(L("Claude stops early: your sentence is still sent, once", "Claude 先收工：那句還是會送，只送一次"), dr.filter { $0 == .enter }.count == 1, dr)
    dr = dropped(speak: false); ok(L("Claude stops early and you said nothing: sends nothing", "Claude 先收工、你沒講話：不送"), !dr.contains(.enter), dr)
    var g = Guard(); ok(L("permission gone: never grabs the keyboard again", "權限沒了：不再攔鍵盤滑鼠"), !g.reopen(1, trusted: false), [])
    g = Guard(); ok(L("one slow moment: carries on", "偶爾慢一下：照常接回去"), g.reopen(1, trusted: true) && g.reopen(30, trusted: true), [])
    g = Guard(); ok(L("stopped again and again: lets go", "一直被停：放手"), (1...3).allSatisfy { g.reopen(Double($0), trusted: true) } && !g.reopen(4, trusted: true), [])
    var w = MicWatch(); w.opened(0); var tries: [Double] = [], extra = 0
    for i in 0..<600 where w.again(Double(i) * 0.05) { tries.append(Double(i) * 0.05) }
    ok(L("mic fails to open: keeps retrying", "麥克風開失敗：會一直重試"), tries.count >= 5 && tries[0] < 1.7 && zip(tries, tries.dropFirst()).allSatisfy { $1 - $0 < 5.2 }, [])
    w = MicWatch(); w.opened(0)
    for i in 0..<600 { w.sound(Double(i) * 0.05); if w.again(Double(i) * 0.05) { extra += 1 } }
    ok(L("mic is fine: never reopened", "麥克風正常：不會亂重開"), extra == 0, [])
    print(bad == 0 ? L("✔ all passed", "✔ 全部通過") : L("✘ \(bad) failed", "✘ \(bad) 項沒過")); exit(bad == 0 ? 0 : 1)
}
if args.contains("--selftest") { selftest() }

// ---------- 按鍵與打字框 ----------
let mine: Int64 = 0x584B  // 自己按的鍵做記號，才分得出是不是使用者按的
func post(_ key: CGKeyCode, _ down: Bool, flags: CGEventFlags, modifier: Bool = false) {
    guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: key, keyDown: down) else { return }
    if modifier { e.type = .flagsChanged }
    e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: mine); e.post(tap: .cghidEventTap)
}
var held = false
var stripping = false  // 從按下到「放開」真的送到為止
var stripTap: CFMachPort?  // 按著 Command 時，把你打的字上的 Command 拿掉
func isClaude(_ pid: pid_t) -> Bool {
    guard pid > 0 else { return false }
    if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.hasPrefix(claudeID) == true { return true }
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: claudeID).first?.bundleURL?.path else { return false }
    var buf = [CChar](repeating: 0, count: 4096)  // 它的小幫手程式也算
    return proc_pidpath(pid, &buf, 4096) > 0 && String(cString: buf).hasPrefix(app + "/")
}
enum Ear { case wait, red, again }
// mic：Claude 有沒有開著麥克風（nil＝看不到）；known：這次打開後看過它開麥克風，才能相信「沒有」是真的沒有
func ear(mic: Bool?, held t: Double, known: Bool) -> Ear {
    guard let mic else { return t > 0.7 ? .red : .wait }
    if mic { return t > 0.3 ? .red : .wait }
    return t < 3 ? .wait : known ? .again : .red
}
func stripDone() { if !held, stripping { stripping = false; if let stripTap { CGEvent.tapEnable(tap: stripTap, enable: false) } } }
func command(_ down: Bool) {
    held = down
    if down { stripping = true; if let stripTap { CGEvent.tapEnable(tap: stripTap, enable: true) } }
    else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { stripDone() } }  // 萬一沒看到「放開」，半秒後也停
    post(54, down, flags: down ? CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10) : [], modifier: true)
}
func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
}
// 現在在哪裡：一般 App 看 App，瀏覽器看網站（同一個瀏覽器裡，聊天和寄信是兩回事）
struct Place: Equatable { let key: String, name: String }
let claudeID = "com.anthropic.claudefordesktop"
let claudePlace = Place(key: claudeID, name: "Claude")
let browsers: Set = ["com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]
var hostTrail = ""  // --debug 用：從打字框往外經過哪些元件，不含內容
func host() -> String? {  // 游標所在網頁的網站；""＝主視窗工具列裡的網址列；其他（對話框、尋找列…）看不出來＝nil
    guard var e = focused() else { return nil }
    var bar = false; hostTrail = ""
    for _ in 0..<60 {
        guard let role = attr(e, kAXRoleAttribute) as? String else { return nil }
        hostTrail += role + " "
        if role == "AXWebArea" { return (attr(e, "AXURL") as? URL)?.host.flatMap { $0.isEmpty ? nil : $0 } }
        if role == kAXSheetRole { return nil }
        if role == kAXToolbarRole { bar = true }
        if role == kAXWindowRole { return bar && attr(e, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole ? "" : nil }
        guard let up = attr(e, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { return nil }
        e = up as! AXUIElement
    }
    return nil
}
func here() -> Place? {
    guard let a = NSWorkspace.shared.frontmostApplication, a.processIdentifier != getpid(), let id = a.bundleIdentifier else { return nil }
    if id == claudeID { return claudePlace }
    let name = a.localizedName ?? id
    guard browsers.contains(id) else { return Place(key: id, name: name) }
    guard let h = host() else { return nil }  // 看不出是哪個網站就當不認得，不聽也不送
    return Place(key: id + "|" + h, name: h.isEmpty ? L("\(name) address bar", "\(name) 網址列") : h)
}
var axReady: pid_t = 0
func focused() -> AXUIElement? {
    guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return nil }
    let a = AXUIElementCreateApplication(app.processIdentifier)
    if axReady != app.processIdentifier {
        AXUIElementSetAttributeValue(a, (browsers.contains(id) ? "AXEnhancedUserInterface" : "AXManualAccessibility") as CFString, kCFBooleanTrue); axReady = app.processIdentifier
    }
    guard let f = attr(a, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
    return (f as! AXUIElement)
}
func boxText() -> String? {
    guard let e = focused(), let role = attr(e, kAXRoleAttribute) as? String, [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) else { return nil }
    var sub: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(e, kAXSubroleAttribute as CFString, &sub)
    if err == .cannotComplete || err == .invalidUIElement || sub as? String == kAXSecureTextFieldSubrole { return nil }  // 密碼框、或問不到是不是密碼框：不碰
    return attr(e, kAXValueAttribute) as? String ?? ""
}

// 游標所在網頁的網址（不含 ? 後面）：同一個網站換了聊天室，也算換地方
func page() -> String {
    guard var e = focused() else { return "" }
    for _ in 0..<60 {
        if attr(e, kAXRoleAttribute) as? String == "AXWebArea" { return (attr(e, "AXURL") as? URL).map { ($0.host ?? "") + $0.path } ?? "" }
        guard let up = attr(e, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { return "" }
        e = up as! AXUIElement
    }
    return ""
}
// 滑鼠點的地方是不是就在現在的打字框裡
func inFocusedBox(_ p: CGPoint) -> Bool {
    guard boxText() != nil, let e = focused(), let v = attr(e, "AXFrame"), CFGetTypeID(v) == AXValueGetTypeID() else { return false }
    var f = CGRect.zero
    return AXValueGetValue(v as! AXValue, .cgRect, &f) && f.contains(p)
}

// 朗讀程式講話時把麥克風音量調到 0，講完調回來 → 用這個知道輪到誰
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

// Claude 真的打開麥克風了沒：按下按鍵後要等一下，紅燈要等它開了才亮，不然你講的開頭會不見
func claudeListening() -> Bool? {  // nil＝這版 macOS 看不到
    guard #available(macOS 14.2, *) else { return nil }
    let sys = AudioObjectID(kAudioObjectSystemObject)
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n) == noErr, n > 0 else { return nil }
    var ids = [AudioObjectID](repeating: 0, count: Int(n) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids) == noErr else { return nil }
    for id in ids {
        var b = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var name: Unmanaged<CFString>?, m = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &b, 0, nil, &m, &name) == noErr, let c = name?.takeRetainedValue() as String?, c.hasPrefix("com.anthropic.claudefordesktop") else { continue }
        b.mSelector = kAudioProcessPropertyIsRunningInput
        var on: UInt32 = 0; m = 4
        if AudioObjectGetPropertyData(id, &b, 0, nil, &m, &on) == noErr, on != 0 { return true }
    }
    return false
}
if args.contains("--probe") { for _ in 0..<40 { print(claudeListening() as Any); usleep(100_000) }; exit(0) }

// ---------- 看門的：另外一條線一直看權限，主程式忙不過來也會放手 ----------
// AXIsProcessTrusted 會一直說「有」，就算權限已經撤掉（實測過），所以真的試開一個攔截，開得起來才算有
func lostPermission() -> String? {
    if !AXIsProcessTrusted() { return "trusted" }
    if !CGPreflightPostEventAccess() { return "post" }
    guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: 1 << CGEventType.tabletProximity.rawValue,
                                    callback: { _, _, e, _ in Unmanaged.passUnretained(e) }, userInfo: nil) else { return "tap" }
    CFMachPortInvalidate(p); return nil
}
func lastUp() { if held { post(54, false, flags: [], modifier: true) } }  // 結束前盡量放開 Command；沒成功的話，按一下右 Command 就好
final class Watchdog {
    private let q = DispatchQueue(label: "handsfree.watchdog", qos: .userInteractive)
    private var ports: [CFMachPort] = [], timer: DispatchSourceTimer?
    func watch(_ p: [CFMachPort], gone: @escaping () -> Void) {
        q.async {
            self.ports = p; self.timer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: self.q); self.timer = t
            t.schedule(deadline: .now() + 0.2, repeating: 0.4)
            t.setEventHandler { if let why = lostPermission() { if args.contains("--debug") { print("   權限沒了：\(why)") }; self.letGo(gone) } }
            t.resume()
        }
    }
    func release(gone: @escaping () -> Void) { q.async { self.letGo(gone) } }
    private func letGo(_ gone: @escaping () -> Void) {
        guard !ports.isEmpty else { return }
        let all = ports; ports = []; timer?.cancel(); timer = nil
        for p in all { CGEvent.tapEnable(tap: p, enable: false); CFMachPortInvalidate(p) }  // 先把鍵盤滑鼠還給人，其他的之後再說
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { done.signal(); gone() }
        if done.wait(timeout: .now() + 2) == .timedOut { lastUp(); _exit(1) }  // 主程式卡住了就直接結束
    }
}

// ---------- 主程式 ----------
final class App: NSObject, NSApplicationDelegate {
    var brain: Brain = { var b = Brain(); b.quiet = pause; b.turns = turns; return b }(), level = 0.0, boxAt = -1.0, boxVal: String?, shiftAt = -1.0, tap: CFMachPort?, lastWarn = "", peak = 0.0, meterAt = 0.0, hush = false, hushAt = 0.0, target = claudePlace, tapped = Set(saved.stringArray(forKey: "places") ?? []).union([claudeID]), place: Place?, placeAt = -1.0, ready = false, downAt = 0.0, earAt = 0.0, deaf = 0, misses = 0, earKnown = false
    let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "listening")  // 不讓 macOS 把背景的它放慢
    var owedBox: AXUIElement?, owedPlace: Place?
    var engine = AVAudioEngine(), micWatch = MicWatch(), micOn = false, observing = false, tapGuard = Guard()
    let dog = Watchdog(), item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func say(_ s: String) { if s != lastWarn { lastWarn = s; print((args.contains("--debug") ? String(format: "%.2f ", now()) : "") + s) } }

    func applicationDidFinishLaunching(_ n: Notification) {
        guard isApp else { makeMenu(); start(); return }
        // 開機時自己開的只待命、不聽；自己點開的才直接聽。要在跳任何視窗之前先看是誰開的
        let byLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        quietStart = startsQuiet(byLogin: byLogin, loginOn: SMAppService.mainApp.status == .enabled, uptime: secondsSinceBoot())
        takeLock()
        if args.contains("--login-on"), SMAppService.mainApp.status != .enabled { setLogin() }
        makeMenu(); draw()
        if Bundle.main.bundlePath.hasPrefix("/Volumes/") || Bundle.main.bundlePath.contains("/AppTranslocation/") {  // 從安裝視窗直接打開
            let leave = popup(L("Is this the installer window?", "這是從安裝視窗打開的嗎？"),
                              L("If you opened it from the installer or the download folder, drag it onto the Applications folder first, then open it from there. macOS may forget the permission otherwise.\n\nIf you keep your apps on an external drive, continue.",
                                "如果是從安裝視窗或下載資料夾打開的，先把它拖進「應用程式」，再從那裡打開，不然權限可能記不住。\n\n如果你本來就把 App 放在外接硬碟，按「還是要開」。"),
                              [L("Quit", "結束"), L("Continue anyway", "還是要開")])
            if leave { exit(0) }
        }
        if AXIsProcessTrusted() { start(); return }
        item.button?.title = L("⚠️ needs permission", "⚠️ 要開權限")
        let go = popup(L("One permission first", "先開一個權限"),
                       L("In the settings page that opens next, turn on “\(appName)” under Accessibility. It holds the dictation key and presses Return for you.\n\nThis app picks it up by itself, no need to reopen.",
                         "等一下打開的設定頁面裡，把「輔助使用」的「\(appName)」打開。它要替你按住聽寫鍵、按送出。\n\n打開後它會自己接著跑，不用重開。"),
                       [L("Open settings", "打開設定"), L("Quit", "結束")])
        guard go else { exit(0) }
        openSettings(); waitForPermission()
    }
    func waitForPermission() {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { t in if lostPermission() == nil { t.invalidate(); self.start(); self.makeMenu() } }
    }
    func permissionGone() {  // 用到一半「輔助使用」被關掉：鍵盤滑鼠已經放開，這裡收尾，等權限回來再接著跑
        round += 1; tap = nil; stripTap = nil; timer?.invalidate(); timer = nil
        while brain.s != .off { _ = brain.toggle(now()) }
        if held { command(false) }
        mic(false); ready = false
        print(L("⚠️ Accessibility was turned off, let go of the keyboard", "⚠️ 輔助使用被關掉，已經放開鍵盤滑鼠"))
        guard isApp else { exit(1) }
        makeMenu(); item.button?.title = L("⚠️ needs permission", "⚠️ 要開權限"); waitForPermission()
    }
    @objc func openSettings() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }
    func applicationWillTerminate(_ n: Notification) { if held { command(false) } }
    func welcome() {
        guard isApp, !saved.bool(forKey: "welcomed") else { return }
        saved.set(true, forKey: "welcomed")
        popup(L("Ready", "準備好了"),
              L("1. In Claude: Settings > Desktop app > Quick write, turn on “Dictate anywhere” and keep the default key, right Command\n2. Click Claude's message box\n3. When the light turns 🔴, talk. Pause, and it sends\n4. Open this app again, or tap right Shift, to stop or start\n\nWhile it's on, anyone talking nearby is sent too.",
                "1. Claude 的 Settings > Desktop app > Quick write，打開 Dictate anywhere，按鍵用預設的右 Command\n2. 點一下 Claude 的對話框\n3. 右上角變 🔴 就開始講，停下來會自動送出\n4. 再點一次這個 App，或碰一下右 Shift，就關掉或再打開\n\n打開的時候，旁邊的人講話也會被送出。"),
              [L("Got it", "知道了")])
    }
    func teach(_ p: Place) -> Bool {  // 第一次在 Claude 以外的地方用：當場講清楚一次，他自己決定要不要開
        guard isApp, p != claudePlace, !p.key.hasSuffix("|"), !saved.bool(forKey: "taught") else { return true }
        if brain.s != .off { stop() }
        let yes = popup(L("Turn it on in \(p.name)?", "要在「\(p.name)」打開嗎？"),
                        L("⚠️ Your words go wherever the cursor is. When you pause, they are sent by themselves. In a chat, the other person gets them right away.\n\nIf you turn it on:\n• Look at the cursor before you talk\n• Tap right Shift when you are done\n• It remembers this place. In every new place you tap right Shift once",
                          "⚠️ 游標在哪裡，話就送到哪裡。停下來就會自己送出，在聊天室的話，對方會直接收到。\n\n打開的話，記得：\n• 開講前先看一眼游標\n• 不用了就碰一下右 Shift 關掉\n• 這個地方它會記得，每個新的地方都要先碰一次右 Shift"),
                        [L("Turn on", "打開"), L("Cancel", "取消")])
        if yes { saved.set(true, forKey: "taught") }
        return yes
    }
    // ---------- App 的選單 ----------
    let menu = NSMenu()
    func makeMenu() {
        menu.removeAllItems()
        func add(_ m: NSMenu, _ t: String, _ a: Selector, tag: Int = 0, on: Bool = false) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; i.tag = tag; i.state = on ? .on : .off; m.addItem(i)
        }
        if !AXIsProcessTrusted() {  // 還沒有權限時，選單只放用得到的
            add(menu, L("Open permission settings…", "打開權限設定…"), #selector(openSettings))
            let tip = NSMenuItem(title: L("Already on? Remove it with “–”, then open this app again", "已經是開的？按「－」移除，再重開這個 App"), action: nil, keyEquivalent: ""); tip.isEnabled = false; menu.addItem(tip)
            menu.addItem(.separator()); add(menu, L("Quit", "結束"), #selector(quit)); item.menu = menu; return
        }
        add(menu, L("Start / stop (tap right Shift)", "開始／關掉（碰一下右 Shift）"), #selector(menuFlip))
        menu.addItem(.separator())
        let p = NSMenu(), pi = NSMenuItem(title: L("Send after a pause of", "停多久就送出"), action: nil, keyEquivalent: "")
        for x in [15, 25, 40] { add(p, L("\(Double(x) / 10) seconds", "\(Double(x) / 10) 秒"), #selector(setPause(_:)), tag: x, on: abs(brain.quiet * 10 - Double(x)) < 0.5) }
        pi.submenu = p; menu.addItem(pi)
        add(menu, L("Wait while replies are read aloud", "電腦朗讀回覆時先不聽"), #selector(setTurns), on: brain.turns)
        add(menu, L("⚠️ Listen everywhere (not recommended)", "⚠️ 到哪裡都直接聽（不建議）"), #selector(setEverywhere), on: saved.bool(forKey: "everywhere"))
        if tapped.count > 1 { add(menu, L("Forget the \(tapped.count - 1) places I tapped", "忘記碰過的 \(tapped.count - 1) 個地方"), #selector(forget)) }
        menu.addItem(.separator())
        add(menu, L("Open at login (waits, does not listen)", "開機自動待命（先不聽）"), #selector(setLogin), on: SMAppService.mainApp.status == .enabled)
        add(menu, L("Quit", "結束"), #selector(quit))
        item.menu = menu
    }
    @objc func setLogin() {
        let app = SMAppService.mainApp
        do {
            if app.status == .enabled { try app.unregister() } else { try app.register() }
            print("login item: \(app.status.rawValue)")
        } catch {
            print("⚠️ login item: \(error)")
            if app.status != .requiresApproval { popup(L("Could not change it", "沒有改成功"), error.localizedDescription, [L("OK", "知道了")]) }
        }
        if app.status == .requiresApproval {
            popup(L("Allow it in Login Items", "還要允許一次"), L("Turn on “\(appName)” in the settings page that opens next.", "等一下打開的「登入項目」裡，把「\(appName)」打開。"), [L("OK", "知道了")])
            SMAppService.openSystemSettingsLoginItems()
        }
        makeMenu()
    }
    @objc func setEverywhere() {
        let on = !saved.bool(forKey: "everywhere")
        if on { guard popup(L("Listen everywhere? (not recommended)", "到哪裡都直接聽？（不建議）"),
                            L("It will listen in any text box you click, with no first tap. In a chat, whatever it hears is sent by itself, even things not meant for that person.\n\nYou can turn this off in the same menu.",
                              "之後點到任何打字框，它都會直接聽，不用先碰右 Shift。點進聊天室的話，它聽到什麼就會自己送出去，包括不是要講給對方聽的話。\n\n想改回來，在同一個選單取消打勾。"),
                            [L("Turn on", "打開"), L("Cancel", "取消")]) else { return } }
        saved.set(on, forKey: "everywhere"); makeMenu()
    }
    func known(_ p: Place) -> Bool { saved.bool(forKey: "everywhere") || tapped.contains(p.key) || p.key.hasSuffix("|") }  // 網址列只是搜尋，不會傳給別人，不用先碰
    var flipID = 0
    @objc func menuFlip() { if tap != nil, timer != nil { flip() } }
    @objc func setPause(_ i: NSMenuItem) { brain.quiet = Double(i.tag) / 10; saved.set(brain.quiet, forKey: "pause"); makeMenu() }
    @objc func forget() { stop(); tapped = [claudeID]; target = claudePlace; saved.removeObject(forKey: "places"); makeMenu() }
    @objc func setTurns() { brain.turns.toggle(); saved.set(brain.turns, forKey: "turns"); makeMenu() }
    @objc func quit() { NSApp.terminate(nil) }
    var timer: Timer?
    var quietStart = false

    var round = 0  // 第幾次啟動；上一次還沒回來的麥克風詢問不算數
    func notYet() {  // 攔截開不起來：App 就繼續等權限，不結束
        guard isApp else { fail(L("✘ No Accessibility permission. Turn it on, then open this again", "✘ 沒有「輔助使用」權限，打開後再開一次")) }
        if let tap { CFMachPortInvalidate(tap) }; tap = nil; item.button?.title = L("⚠️ needs permission", "⚠️ 要開權限"); waitForPermission()
    }
    func start() {
        let mask = [CGEventType.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        // 平常只聽、不攔，所以不會卡住鍵盤滑鼠
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                callback: { _, type, e, _ in me.onEvent(type, e) }, userInfo: nil)
        guard let tap else { notYet(); return }
        round += 1; let mineRound = round
        // 會攔的只有這個：我按著 Command 時才開、只管打字、不碰滑鼠。後開的排在前面，會比上面那個先看到
        guard let strip = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
                                            callback: { _, type, e, _ in me.onStrip(type, e) }, userInfo: nil) else { notYet(); return }
        stripTap = strip; CGEvent.tapEnable(tap: strip, enable: held)
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)  // 別的 App 卡住時不等它，免得拖慢你的鍵盤
        tapGuard = Guard(); dog.watch([tap, strip]) { self.permissionGone() }
        if !observing { for n in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {  // 睡眠、切換使用者：放開按鍵並關掉
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { _ in if self.brain.s != .off { self.stop() } }
        } }
        for p in [tap, strip] { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, p, 0), .commonModes) }
        AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async {
            guard ok else { fail(L("✘ No microphone permission. Turn it on in System Settings > Privacy & Security > Microphone", "✘ 沒有麥克風權限，請到系統設定 > 隱私權與安全性 > 麥克風打開")) }
            guard self.tap != nil, self.round == mineRound else { return }  // 問麥克風權限時，輔助使用又被關掉
            if !self.observing { self.observing = true
                NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { n in
                    guard self.micOn, (n.object as? AVAudioEngine) === self.engine else { return }
                    self.micWatch.heard = 0; self.micWatch.tried = self.now() - 1.2  // 換麥克風（例如接上耳機）：等 0.3 秒讓它換好再重開
                }
            }
            self.timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in self.tick() }
            self.draw(); print(L("✔ Ready: tap right Shift to start, tap again to stop. Control+C quits", "✔ 準備好了：碰一下「右 Shift」開始，再碰一下關掉。結束程式按 Control＋C"))
            self.welcome()
            if args.contains("--on") || (isApp && !self.quietStart) { self.on() }
            self.quietStart = false
        } }
    }
    func on() { run(brain.toggle(now())); mic(true); say(L("🟡 On", "🟡 打開了")) }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {  // 已經開著又點一次圖示：開始／關掉
        if tap != nil, timer != nil { if brain.s == .off { on() } else { stop() } }
        return false
    }
    func mic(_ on: Bool) {
        if on { micWatch.opened(now()) }
        openMic(on)
    }
    func openMic(_ on: Bool) {
        micOn = on; engine.inputNode.removeTap(onBus: 0); engine.stop(); level = 0
        guard on else { return }
        engine = AVAudioEngine()  // 每次都用新的，舊的會記著換掉之前的麥克風
        let f = engine.inputNode.inputFormat(forBus: 0), mine = engine
        guard f.channelCount > 0, f.sampleRate > 0 else { print(L("✘ No microphone right now", "✘ 現在沒有麥克風")); return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak mine] buf, _ in
            guard let p = buf.floatChannelData?[0], buf.frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<Int(buf.frameLength) { sum += p[i] * p[i] }
            let v = Double((sum / Float(buf.frameLength)).squareRoot())
            DispatchQueue.main.async { guard self.engine === mine else { return }; self.level = v; self.micWatch.sound(self.now()) }
        }
        do { try engine.start() } catch { print(L("✘ Microphone failed, will retry: ", "✘ 麥克風開不起來，會再試：") + "\(error.localizedDescription)") }
    }
    func draw() {
        let title: String
        if brain.s == .off { title = L("🎙️ off", "🎙️關") }
        else if micWatch.fails >= 2 { title = L("⚠️ no sound from the mic", "⚠️麥克風沒聲音") }
        else if brain.s == .hold { if ready { return }; title = misses >= 3 ? L("⚠️ Claude isn't listening", "⚠️Claude 沒在聽") : L("🟡 …", "🟡等一下") }
        else if hush { title = L("🔵 speaking", "🔵電腦在講") }
        else if brain.s == .wait { title = L("🟡 sending", "🟡送出中") }
        else if brain.s == .rest { title = L("🔵 waiting", "🔵等電腦回") }
        else if misses >= 3, place == target { title = L("⚠️ Claude isn't listening", "⚠️Claude 沒在聽") }
        else if now() < brain.resumeAt + 0.4 { title = L("🟡 …", "🟡等一下") }
        else if place != target { title = L("⚪️ first time here? Tap right Shift", "⚪️第一次來？碰一下右 Shift") }
        else { title = L("🟡 click the text box", "🟡點一下打字框") }
        if item.button?.title != title { item.button?.title = title }
    }
    func run(_ acts: [Act]) {
        for a in acts {
            switch a {
            case .down: command(true); ready = false; deaf = 0; downAt = now(); if args.contains("--debug") { print(String(format: "%.2f ⌘", downAt)) }
            case .up:
                command(false)
                if args.contains("--debug") { print(String(format: "   （這段最大聲 %.4f，背景 %.4f，講話 %.1f 秒）", peak, brain.floor, brain.loudTime)) }
                peak = 0; lastWarn = ""
            case .enter:
                guard here() == target, boxText() != nil, sameBox(), !brain.carry || sameOwedBox(now()) else { say(L("⚠️ You moved or left the text box, not sent", "⚠️ 你換地方了，或游標不在打字框，沒有送出")); break }
                post(36, true, flags: []); post(36, false, flags: []); say(L("✔ Sent", "✔ 送出"))
            case .off: mic(false); say(L("🎙️ Quiet for 10 minutes, turned off", "🎙️ 10 分鐘沒講話，先關掉"))
            }
        }
        draw()
    }
    @objc func flip() { flipID += 1; flip(tries: 5, id: flipID, pid: NSWorkspace.shared.frontmostApplication?.processIdentifier) }
    func flip(tries: Int, id: Int, pid: pid_t?) {
        guard id == flipID, pid == NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }  // 等的時候換了地方或又碰了鍵盤滑鼠，這一下就不算
        let p = here()
        if p == nil {  // 瀏覽器剛開始要一點時間才讓人看到網頁
            if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.flip(tries: tries - 1, id: id, pid: pid) }; return }
            say(L("⚠️ Can't tell which site this is. Click the text box, then tap again", "⚠️ 認不出是哪個網站，先點一下打字框再碰"))
            if args.contains("--debug") { print("   \(hostTrail)") }
            if brain.s != .off { stop() }
            return
        }
        if let p, brain.s == .off || !known(p) {  // 開始，或在別的地方碰：搬到這裡聽
            guard brain.s == .off || boxText() != nil else { stop(); return }
            if !tapped.contains(p.key), !teach(p) { return }
            if brain.s != .off { stop() }
            target = p; if tapped.insert(p.key).inserted { saved.set(tapped.subtracting([claudeID]).sorted(), forKey: "places"); makeMenu() }  // 碰過的地方一直記得，下次打開也是
            if p != claudePlace { say("📍 \(p.name)") }
        }
        let acts = brain.toggle(now()); mic(brain.s != .off)
        say(brain.s == .off ? L("🎙️ Off", "🎙️ 關掉了") : L("🟡 On", "🟡 打開了")); run(acts)
    }
    func stop() { while brain.s != .off { run(brain.toggle(now())) }; mic(false); say(L("🎙️ Off", "🎙️ 關掉了")); draw() }
    // 講話的時候在哪個框，就只送那個框（Claude 自己的對話不用這麼嚴，新對話送出後框會換掉）
    var heldBox: AXUIElement?, heldPage = "", bindAt = 0.0
    func bind(_ t: Double) { if t - bindAt > 0.3 { bindAt = t; heldBox = focused(); heldPage = target == claudePlace ? "" : page() } }
    func sameBox() -> Bool {
        if target == claudePlace { return true }
        guard let a = heldBox, let b = focused() else { return false }
        return CFEqual(a, b) && heldPage == page()
    }
    func sameOwedBox(_ t: Double) -> Bool {
        guard t - brain.owedAt < 30, let a = owedBox, let b = focused(), place == owedPlace else { return false }
        return CFEqual(a, b)
    }
    func notHearing(_ t: Double) {
        let dropped = ready; misses += 1; deaf = 0; ready = false; run(brain.missed(t, tries: misses, dropped: dropped))
        if brain.owed { owedBox = heldBox; owedPlace = target }  // 只認開口時的那個框；游標已經換框，那句就不送，免得送出別框的草稿
        say(misses < 3 ? L("⚠️ Claude isn't listening, trying again", "⚠️ Claude 沒有在聽，再試一次")
                       : L("⚠️ Claude still isn't listening. Is it open, and is “Dictate anywhere” on?", "⚠️ Claude 一直沒在聽：看一下 Claude 有沒有開著、Dictate anywhere 有沒有打開"))
    }
    func tick() {
        let t = now()
        if micOn, micWatch.again(t) { say(L("⚠️ No sound from the mic, reopening it", "⚠️ 麥克風沒聲音進來，重開")); openMic(true) }
        if brain.s != .off, t - placeAt > 0.2 { placeAt = t; let p = here()
            if args.contains("--debug"), p != place { print(String(format: "%.2f 在 %@", t, p?.name ?? "認不出來：\(hostTrail)")) }
            place = p
        }
        if brain.s == .idle, let p = place, p != target, known(p) { target = p }
        let front = brain.s != .off && place == target
        let was = brain.s
        peak = max(peak, level)
        if was == .hold {  // 紅燈只在 Claude 真的在聽時亮；聽到一半斷了也要發現
            let c = claudeListening(); if c != false { deaf = 0 }; if c == true { earKnown = true }
            if !ready {
                switch ear(mic: c, held: t - downAt, known: earKnown) {
                case .wait: break
                case .red: ready = true; meterAt = 0; if c != false { misses = 0 }; say(L("🔴 Listening", "🔴 在聽"))
                case .again: notHearing(t)
                }
            } else if c == true { deaf = 0 } else if c == false, earKnown { deaf += 1; if deaf >= 3 { notHearing(t) } }
        }
        if brain.s == .hold, ready, micWatch.fails < 2, t - meterAt > 0.3 {  // 選單列的音量格：看得到它有沒有聽到你
            meterAt = t
            let n = level < 0.002 ? 0 : min(5, 1 + Int(log2(level / 0.002)))
            item.button?.title = L("🔴 on ", "🔴在聽") + String(repeating: "▮", count: n) + String(repeating: "▯", count: 5 - n)
        }
        if t - hushAt > 0.1 {
            hushAt = t; let h = micMuted()
            if h != hush { hush = h; if brain.s != .off { say(h ? L("🔵 Mic muted, waiting", "🔵 電腦在講話，先放手") : L("🔵 Your turn", "🔵 電腦講完了，換你")) } }
        }
        if brain.owed || brain.carry, !sameOwedBox(t) { run(brain.forget(t, box: boxText())) }
        if brain.s == .hold, brain.loudTime == 0, front { bind(t) }
        run(brain.tick(t, level: level, front: front, hush: hush) {
            if t - self.boxAt > 0.2 {
                self.boxAt = t; let v = boxText()
                if args.contains("--debug"), v?.count != self.boxVal?.count { print(String(format: "%.2f 框裡 %@ 字", t, v.map { "\($0.count)" } ?? "讀不到")) }  // 只印字數
                self.boxVal = v
            }
            return self.boxVal
        })
        if was == .wait, brain.owed { owedBox = target == claudePlace ? focused() : heldBox; owedPlace = place }
        if brain.s == .idle, !hush, t > brain.resumeAt + 1.5 { say(front ? L("🟡 Click the message box", "🟡 請點一下對話框") : L("🟡 Another app is in front, not listening", "🟡 切到別的 App，先不聽")) }
        draw()
        if was == .wait, brain.s == .idle, brain.changedAt < 0, front { say(L("⚠️ Heard you, but no text arrived", "⚠️ 有聽到聲音，但字沒有進來")) }
    }
    func onStrip(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if type == .tapDisabledByUserInput, !stripping { return Unmanaged.passUnretained(e) }  // 自己關的
            if held { run(brain.userTouched(now())) }  // 改不了按鍵就先放開 Command；下次按住再開
            if !tapGuard.reopen(now(), trusted: lostPermission() == nil) { dog.release { self.permissionGone() } }
            return Unmanaged.passUnretained(e)
        }
        if e.getIntegerValueField(.eventSourceUserData) != mine, stripping {  // 我正按著 Command，你打的字不可以變成快速鍵（例如 Q 變成結束）
            e.flags = CGEventFlags(rawValue: e.flags.rawValue & ~(CGEventFlags.maskCommand.rawValue | 0x10))
        }
        return Unmanaged.passUnretained(e)
    }
    func onEvent(_ type: CGEventType, _ e: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { 
            run(brain.userTouched(now()))
            if let tap, tapGuard.reopen(now(), trusted: lostPermission() == nil) { CGEvent.tapEnable(tap: tap, enable: true) }
            else { dog.release { self.permissionGone() } }
            return Unmanaged.passUnretained(e)
        }
        if e.getIntegerValueField(.eventSourceUserData) == mine {
            if type == .flagsChanged, !e.flags.contains(.maskCommand) { stripDone() }
            return Unmanaged.passUnretained(e)
        }
        let key = e.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged && key == 60 {  // 右 Shift：按下到放開 0.35 秒內、中間沒按別的，才算「碰一下」
            if e.flags.contains(.maskShift) { shiftAt = now() }
            else if shiftAt >= 0, now() - shiftAt < 0.35 { shiftAt = -1; DispatchQueue.main.async { self.flip() } }
            return Unmanaged.passUnretained(e)
        }
        shiftAt = -1
        let from = pid_t(e.getIntegerValueField(.eventSourceUnixProcessID))  // 0＝真的鍵盤滑鼠
        if args.contains("--debug"), brain.s == .hold || brain.s == .wait { print(String(format: "%.2f ✋ %@ type=%d pid=%d", now(), isClaude(from) ? "Claude 打字" : "你碰了", type.rawValue, from)) }
        if isClaude(from) { if type == .keyDown { brain.claudeTyped(now()) }; return Unmanaged.passUnretained(e) }
        flipID += 1
        let click = type == .leftMouseDown || type == .rightMouseDown, busy = brain.s == .hold || brain.s == .wait || brain.owed
        let inBox = type == .leftMouseDown && busy && place == target && inFocusedBox(e.location)
        if inBox { owedBox = focused(); owedPlace = place }
        let acts = brain.userTouched(now(), click: click, inBox: inBox)
        if !acts.isEmpty { run(acts) }
        return Unmanaged.passUnretained(e)
    }
}
// 收到結束訊號：請主程式放開 Command 再走；它 1 秒沒反應就直接走
let signals: [DispatchSourceSignal] = [SIGINT, SIGTERM, SIGHUP].map { n in
    signal(n, SIG_IGN)
    let q = DispatchSource.makeSignalSource(signal: n, queue: .global(qos: .userInteractive))
    q.setEventHandler { DispatchQueue.main.async { if held { command(false) }; exit(0) }; usleep(1_000_000); lastUp(); _exit(0) }
    q.resume(); return q
}
if !isApp, !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) {
    fail(L("✘ Allow Accessibility access, then run again", "✘ 還沒有「輔助使用」權限，允許之後再跑一次"))
}
// 同時只能開一支，不然兩支會搶著按鍵
func takeLock() {
    let lock = open(NSTemporaryDirectory() + "claude-handsfree.lock", O_CREAT | O_RDWR, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        fail(L("✘ Already running. Look for 🎙️ in the menu bar, or press Control+C in its terminal", "✘ 已經有一支在跑了：看右上角有沒有 🎙️，或到開它的終端機按 Control＋C"))
    }
}
if !isApp { takeLock() }
let me = App()
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.delegate = me
NSApplication.shared.run()
