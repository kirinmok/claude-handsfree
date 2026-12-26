# claude-handsfree

**Tap once, then just talk. Pause, and your message is sent.**

碰一下，就能一直講。講完停一下，自動送出。（[中文說明](#中文)）

A tiny macOS helper for dictation with the Claude desktop app. Works in Claude, and in other apps and websites too. One Swift file, no dependencies.

> Unofficial personal project, not affiliated with Anthropic.

## Why

Claude's desktop dictation is great, but you hold a key while you talk, then press Return to send.
I usually want to talk because my hands are busy. I was making a papier-mâché model, with bits of paper stuck to all ten fingers.
It helps me say things I used to skip.

## Use it

### Download the app

Works with your own Claude account. Per Anthropic, Quick write is in beta on Free, Pro, Max and Ultra, and not on Team or Enterprise yet. I have only tested it on Max. You need macOS 14 or later.

1. Download the zip from [Releases](https://github.com/kirinmok/claude-handsfree/releases/latest), unzip it, and move **Handsfree for Claude** to Applications
2. Open it. macOS will block it the first time, because I don't have a paid Apple developer account. If you're fine with that, go to **System Settings > Privacy & Security** and click **Open Anyway**
3. Allow Accessibility and Microphone when asked. After updating the app, if it still says ⚠️, remove it from the Accessibility list with “–” and open it again
4. In Claude, turn on **Settings > Desktop app > Quick write > Dictate anywhere** (keep the default key, right Command)
5. Click Claude's message box, tap **right Shift**, and talk. Pause, and it sends. Tap right Shift again to stop

Wait for 🔴 before you talk. It lights up once Claude is really listening, so your first words are not lost.

The 🎙️ menu in the menu bar has the pause length and Quit. It uses your own Claude account.

### Use it in other apps

Click a text box in another app or website and tap **right Shift** there. Claude has to be running, because Claude does the dictation.

It types and sends there, the same as in Claude. I have tried it in the ChatGPT and Muse apps, and on Facebook and in the address bar in Chrome. Others should work, but I haven't tested them. If you switch to another app or website, it pauses. Tap right Shift once in each place you want to use. It remembers them, even after you quit, so you only do this once per place. Claude itself is always remembered. To clear the list, use "Forget the places I tapped" in the 🎙️ menu. Think twice before tapping in a chat with real people.

**Be careful in chats with real people.** A misheard word goes out right away.

### Or build it yourself

You need macOS, the Claude desktop app with **Settings > Desktop app > Quick write > Dictate anywhere** turned on (default key: right Command), and Xcode Command Line Tools.

```bash
swiftc -O handsfree.swift -o handsfree
./handsfree
```

macOS will ask for Accessibility and Microphone access the first time.

1. Click Claude's message box
2. Tap **right Shift**. The menu bar shows 🔴
3. Talk. Pause for about 2.5 seconds and it sends, then keeps listening
4. Tap right Shift again to stop. Control+C quits

### Or let your AI agent install it

Paste this into Claude Code, Codex, or any coding agent:

```text
Please help me install https://github.com/kirinmok/claude-handsfree on my Mac.
Read README.md and handsfree.swift first, and tell me in plain words what it does and what permissions it needs.
If I agree, clone it, compile it with swiftc, and run ./handsfree --selftest.
Don't change any system settings for me. Then give me the command to start it in my own Terminal, and walk me through the permissions.
```

## What it does

It holds right Command for you, lets go when you stop talking, waits for the text to appear, then presses Return.

- It presses Return only in Claude and in places where you tapped right Shift, when that place is in front, the cursor is in a text box, and new text has arrived
- It skips password boxes
- Touch the keyboard or mouse and it lets go, then resumes 3 seconds after typing, or about 1 second after a click
- It doesn't record or upload anything itself. It only reads the microphone's volume level. Your settings and the list of places you tapped (app or website names) stay on your Mac. Claude does the dictation
- It turns itself off after 10 minutes of silence

## Before you run it

- While it's on, **anyone talking nearby is transcribed and sent too**. Turn it off around other people
- There's no confirmation step. Misheard words get sent
- Accessibility is a powerful permission. It's one file, under 450 lines, so please read the code first
- Tested on one Mac so far. A Claude update may break it

## Options

- `--pause 1.5` sends after a shorter (or longer) pause, 0.8 to 10 seconds
- `--turns` stops listening while your text-to-speech reads a reply. Your TTS must set the microphone volume to 0 while it speaks
- `--on` starts listening right away
- `--selftest` runs the built-in simulations

If you use Claude Code in a terminal, look at its built-in `/voice` tap mode first.

## Feedback welcome

This is day one, and I'm still fixing things. If it breaks, feels slow, or cuts you off, please [open an issue](https://github.com/kirinmok/claude-handsfree/issues) and tell me:

- your macOS version and Claude app version
- what you did, and what happened
- what the terminal printed (remove anything private first)

"It works on my Mac" helps too. Any language is fine.

If it frees your hands too, a ⭐ would make my day.

---

# 中文

## 為什麼做這個

Claude 桌面版的聽寫很準，但要一直壓著按鍵，講完還要自己按送出。
會想用講的，常常就是因為手沒空。

## 怎麼用

### 下載 App

用你自己的 Claude 帳號就能用。官方說明：Quick write 目前是測試版，Free、Pro、Max、Ultra 都有，Team 和 Enterprise 還沒有。我自己只試過 Max。需要 macOS 14 以上。

1. 到 [Releases](https://github.com/kirinmok/claude-handsfree/releases/latest) 下載 zip，解壓縮，把 **Handsfree for Claude** 拖進「應用程式」
2. 打開它。第一次 macOS 會擋，因為我沒有付費的 Apple 開發者帳號。你可以接受的話，到**系統設定 > 隱私權與安全性**按**強制打開**
3. 跳出來時，允許「輔助使用」和「麥克風」。更新 App 後如果還是顯示 ⚠️，在「輔助使用」清單按「－」移除它，再打開一次
4. 在 Claude 打開 **Settings > Desktop app > Quick write > Dictate anywhere**（按鍵用預設的右 Command）
5. 點一下 Claude 的對話框，碰一下**右 Shift**，直接講。停下來就送出，再碰一下關掉

看到 🔴 再開口。Claude 真的開始聽了它才會亮，開頭的字才不會漏掉。

右上角 🎙️ 選單可以改停頓秒數、結束程式。用的是你自己的 Claude 帳號。

### 在別的 App 也能用

點一下別的 App 或網站的打字框，在那裡碰一下**右 Shift** 就好。Claude 要開著，因為聽寫是 Claude 做的。

跟在 Claude 一樣，講完就送出。目前試過 ChatGPT 和 Muse 的 App，還有 Chrome 裡的 Facebook 和網址列（搜尋）；其他的應該也可以，但我還沒試。你切到別的 App 或網站，它就先停。想用的地方，各碰一次右 Shift。它會一直記得，關掉重開也不用再碰；回到 Claude 一定會聽。想清掉，選單裡按「忘記碰過的地方」。跟真人聊天的地方，碰之前先想一下。

**跟真人聊天時要小心**，聽錯的字會馬上送出去。

### 或是自己編譯

需要：macOS、Claude 桌面版（已打開 Settings > Desktop app > Quick write 的 Dictate anywhere，按鍵用預設的右 Command）、Xcode Command Line Tools。

```bash
swiftc -O handsfree.swift -o handsfree
./handsfree
```

第一次會要求「輔助使用」和「麥克風」權限。

1. 點一下 Claude 的對話框
2. 碰一下**右 Shift**，選單列出現 🔴在聽
3. 直接講。停大約 2.5 秒，自動送出，然後繼續聽
4. 再碰一下右 Shift 關掉。Control＋C 結束程式

### 不會寫程式？請你的 AI 幫你裝

把這段貼給 Claude Code、Codex 或其他 AI 助手：

```text
請幫我在 Mac 上安裝 https://github.com/kirinmok/claude-handsfree
先讀 README.md 和 handsfree.swift，用白話告訴我它會做什麼、需要哪些權限。
我同意後，再下載、用 swiftc 編譯，並執行 ./handsfree --selftest 確認正常。
不要替我改系統設定。最後給我在自己的終端機啟動的指令，並一步一步教我開權限。
```

## 它做了什麼

替你按住右 Command，聽到你停下來就放開，等字進到對話框再按 Return。

- 只在 Claude 和你碰過右 Shift 的地方，而且那裡在最前面、游標在打字框、真的有新的字時，才會按 Return
- 密碼框不碰
- 你一碰鍵盤或滑鼠，它就放手：打字後等 3 秒，點滑鼠後約 1 秒就繼續
- 自己不錄音、不連網，只看麥克風音量大小；設定和碰過的地方（App 或網站名稱）只存在你的 Mac；聽寫由 Claude 處理
- 10 分鐘沒人講話會自己關

## 請先知道

- 打開的時候，旁邊的人講的話也會被聽寫、送出。有別人在請關掉
- 講錯了也會直接送出，沒有確認
- 輔助使用是很大的權限。只有一個檔、不到 450 行，請先讀過程式再執行
- 目前只在一台 Mac 上試過。Claude 改版後可能失效

## 選項

- `--pause 1.5`：停幾秒算講完，0.8 到 10 秒
- `--turns`：電腦朗讀回覆時先不聽，朗讀完換你。朗讀程式要在朗讀時把麥克風音量調到 0
- `--on`：一打開就開始聽
- `--selftest`：跑內建的模擬測試

## 歡迎回饋

今天才剛做好，還在邊用邊修。壞了、太慢、話講一半就被送出，都歡迎[留言告訴我](https://github.com/kirinmok/claude-handsfree/issues)：

- macOS 和 Claude 的版本
- 你做了什麼、結果怎樣
- 終端機印出什麼（私人的內容請先刪掉）

「我這台可以用」也很有幫助，寫中文就好。

## License

MIT
