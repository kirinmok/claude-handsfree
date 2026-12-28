# Handsfree for Claude: hands-free voice typing on Mac

**Tap once, then just talk. Pause, and your message is sent.**

碰一下，就能一直講。講完停一下，自動送出。（[中文說明](#中文)）

**📖 Picture guide · 圖解安裝：** [English](images/guide/en.png) · [繁體中文](images/guide/zh-TW.png) · [日本語](images/guide/ja.png) · [한국어](images/guide/ko.png) · [Tiếng Việt](images/guide/vi.png) · [Français](images/guide/fr.png) · [Deutsch](images/guide/de.png)

<sub>Translated with AI. Spotted a mistake? Please tell me. The app itself is in English and Traditional Chinese for now.</sub>

A free, open-source Mac app for hands-free dictation (speech to text) with the Claude desktop app. No key to hold, no API key. Works in Claude, and in other apps and websites too. One Swift file, no dependencies.

> Unofficial personal project, not affiliated with Anthropic.

## Why

Claude's desktop dictation is great, but you hold a key while you talk, then press Return to send.
I usually want to talk because my hands are busy. I was making a papier-mâché model, with bits of paper stuck to all ten fingers.
It helps me say things I used to skip.

## Use it

### Download the app

Works with your own Claude account. Per Anthropic, Quick write is in beta on Free, Pro, Max and Ultra, and not on Team or Enterprise yet. I have only tested it on Max. You need macOS 14 or later.

If you tried it and it helps, a star ⭐ is welcome. If it does not, please tell me what went wrong.

> [!WARNING]
> **Your words go wherever the cursor is.** Check it before you talk, especially in chat apps: if the cursor is still in a conversation, what you say is sent to that person. Tap right Shift to turn it off when you are done.
>
> Wait for your words to appear before you switch. If you move too soon, Claude may type them into the new box. Turn it off before you enter a password.

1. Download the **.dmg** from [Releases](https://github.com/kirinmok/claude-handsfree/releases/latest), open it, and drag **Handsfree for Claude** onto the Applications folder next to it. That's the whole install
2. Open it from Applications. macOS will block it the first time, because I don't have a paid Apple developer account. If you're fine with that, go to **System Settings > Privacy & Security** and click **Open Anyway**
3. A small window asks for one permission. Click **Open settings** (the app is not in the list until you do), then turn on **Handsfree for Claude**. Still not in the list? Click **+** at the bottom and pick it from Applications. Then allow Microphone when asked. After updating the app, if it still says ⚠️, remove it from the Accessibility list with “–” and open it again

4. In Claude, turn on **Settings > Desktop app > Quick write > Dictate anywhere** (keep the default key, right Command)
5. Click Claude's message box and talk. Pause, and it sends

**On and off:** it starts listening when you open it. Open it again to stop, once more to start. Tapping right Shift does the same. There is no window, only a light in the menu bar at the top right. Drag it to the Dock to keep it one click away.

Wait for 🔴 before you talk. It lights up once Claude is really listening, so your first words are not lost. If you see ⚠️ instead, check that Claude is open and "Dictate anywhere" is on.

The 🎙️ menu in the menu bar has the pause length, "Open at login" and Quit. With "Open at login" ticked, it waits quietly after a restart and listens only when you tap right Shift. It uses your own Claude account.

### Use it in other apps

Click a text box in another app or website and tap **right Shift** there. Claude has to be running, because Claude does the dictation.

It types and sends there, the same as in Claude. I have tried it in the ChatGPT and Muse apps, and on Facebook and in the address bar in Chrome. Others should work, but I haven't tested them. ### ⚪️ Gray means "not here yet". It's a safety feature

The first time you click into a new app or website, the light is gray and it does not listen. **This is on purpose.** Otherwise, clicking into a chat could send whatever is being said in the room.

- **Tap right Shift once** in that place. The light turns 🔴 and it remembers. You only do this once per place, even after you quit
- An app and its website count as two places
- Claude and the browser's address bar never need the tap. The address bar only searches
- To make it forget, use "Forget the places I tapped" in the 🎙️ menu
- Out of the box it only listens in Claude. The first time you use it somewhere else, it tells you what will happen and you decide. Don't want the first tap at all? Turn on **Listen everywhere** in the 🎙️ menu. Not recommended: every chat you click into is live

**Be careful in chats with real people.** Once you tap there, whatever it hears goes out by itself, misheard words too. If you're not sure, don't tap.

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

- It presses Return only in Claude, the address bar, and places where you tapped right Shift (or anywhere, if you ticked that), when that place is in front, the cursor is in a text box, and new text has arrived
- It skips password boxes
- Touch the keyboard or mouse and it lets go, then resumes 3 seconds after typing, or about 1 second after a click
- It doesn't record or upload anything itself. It only reads the microphone's volume level, and the text box you are in, to know when your words have arrived (kept in memory only, never logged). Your settings and the list of places you tapped (app or website names) stay on your Mac. Claude does the dictation. [Anthropic says](https://support.claude.com/en/articles/18981055) it doesn't store the audio, or the text unless "Clean up dictation" is on or you ask Claude to work on it. What you send is kept by the app you send it to
- It turns itself off after 10 minutes of silence

## Before you run it

- While it's on, **anyone talking nearby is transcribed and sent too**. Turn it off around other people
- There's no confirmation step. Misheard words get sent
- Accessibility is a powerful permission. It's one file, under 600 lines, so please read the code first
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

試過覺得好用，再幫我點一顆星 ⭐（右上角 Star）。不好用也請跟我說，我來改。

> [!WARNING]
> **游標在哪裡，話就送到哪裡。** 開講之前先看一眼游標，尤其是 LINE、臉書、Messenger：忘記游標停在聊天室，你講的話會直接傳給對方。不用的時候碰一下右 Shift 關掉。
>
> 講完等字出來，再切到別的地方。太快切走的話，Claude 可能把字打進新的那一格。密碼框也一樣：輸入密碼前先關掉。

### 下載 App

第一次裝？看[圖解安裝說明](images/guide/zh-TW.png)，要按的地方都圈起來了。

用你自己的 Claude 帳號就能用。官方說明：Quick write 目前是測試版，Free、Pro、Max、Ultra 都有，Team 和 Enterprise 還沒有。我自己只試過 Max。需要 macOS 14 以上。

1. 到 [Releases](https://github.com/kirinmok/claude-handsfree/releases/latest) 下載 **.dmg**，打開它，把 **Handsfree for Claude** 拖到旁邊的「Applications」（應用程式），這樣就裝好了
2. 到「應用程式」打開它。第一次 macOS 會擋，因為我沒有付費的 Apple 開發者帳號。你可以接受的話，到**系統設定 > 隱私權與安全性**按**強制打開**
3. 會跳出一個小視窗要一個權限。按「**打開設定**」（沒按的話，清單裡找不到它），再把 **Handsfree for Claude** 打開。還是沒有？按清單下面的「**＋**」，從「應用程式」選它。接著允許「麥克風」。更新 App 後如果還是顯示 ⚠️，在「輔助使用」清單按「－」移除它，再打開一次

4. 在 Claude 打開 **Settings > Desktop app > Quick write > Dictate anywhere**（按鍵用預設的右 Command）
5. 點一下 Claude 的對話框，直接講。停下來就送出

**開和關**：打開就開始聽；再打開一次就關掉，再一次又開始。碰一下右 Shift 也一樣。它沒有視窗，只有右上角一個燈。拖到 Dock 上，以後點一下就好。

看到 🔴 再開口。Claude 真的開始聽了它才會亮，開頭的字才不會漏掉。看到 ⚠️ 的話，檢查 Claude 有沒有開著、Dictate anywhere 有沒有打開。

右上角 🎙️ 選單可以改停頓秒數、設成「開機自動待命」、結束程式。打勾之後，重開機它會自己待命，先不聽，碰一下右 Shift 才開始。用的是你自己的 Claude 帳號。

### 在別的 App 也能用

點一下別的 App 或網站的打字框，在那裡碰一下**右 Shift** 就好。Claude 要開著，因為聽寫是 Claude 做的。

跟在 Claude 一樣，講完就送出。目前試過 ChatGPT 和 Muse 的 App，還有 Chrome 裡的 Facebook 和網址列（搜尋）；其他的應該也可以，但我還沒試。

### ⚪️ 灰燈不是壞掉，是安全機制

第一次點進一個新的 App 或網站，燈是灰色的，它不會聽。**這是故意的**：不然你一點進聊天室，旁邊講的話可能就直接傳出去了。

- 在那裡**碰一次右 Shift**，變 🔴 就記住了。每個地方只要碰這一次，關掉重開也記得
- 同一家的 App 和網站，算兩個地方
- Claude 和瀏覽器的網址列不用碰，網址列只是搜尋
- 想讓它忘記，選單裡按「忘記碰過的地方」
- 一開始只在 Claude 裡聽。第一次在別的地方用，它會先告訴你會發生什麼事，你自己決定要不要開。完全不想碰第一下，可以到 🎙️ 選單打開「**到哪裡都直接聽**」，但不建議：點進哪個聊天室，哪裡就在聽

**跟真人聊天的地方要小心**：碰過之後，它聽到什麼就會自己送出去，聽錯的也會。不確定就先不要碰。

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

- 只在 Claude、網址列和你碰過右 Shift 的地方（或你勾了「到哪裡都直接聽」），而且那裡在最前面、游標在打字框、真的有新的字時，才會按 Return
- 密碼框不碰
- 你一碰鍵盤或滑鼠，它就放手：打字後等 3 秒，點滑鼠後約 1 秒就繼續
- 自己不錄音、不連網，只看麥克風音量大小，還有你正在用的打字框（才知道字到了沒，只放在記憶體、不記錄）；設定和碰過的地方（App 或網站名稱）只存在你的 Mac。聽寫由 Claude 處理，[官方說明](https://support.claude.com/en/articles/18981055)寫著不存聲音；文字也不存，除非你開了「Clean up dictation」或再請 Claude 處理它。送出去的字，由你送去的那個 App 保存
- 10 分鐘沒人講話會自己關

## 請先知道

- 打開的時候，旁邊的人講的話也會被聽寫、送出。有別人在請關掉
- 講錯了也會直接送出，沒有確認
- 輔助使用是很大的權限。只有一個檔、不到 600 行，請先讀過程式再執行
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
