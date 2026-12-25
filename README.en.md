# RimeLingo

[中文](README.md) · [Website](https://rimelingo.top/en/)

RimeLingo (灵译输入法) is a Chinese input method for macOS. It is based on the open-source input method [AIME](https://github.com/zoolapp/aime) and uses the [RIME](https://rime.im) engine. Besides everyday pinyin input, it translates what you type into English, Japanese and many other languages as you go and inserts the translation once you confirm it. It can also translate text you have selected in an input field.

## A quick look

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/translation-live-en-dark.png">
  <img src="screenshots/translation-live-en-light.png" alt="Live translation: the English translation appears next to the cursor while you type Chinese" width="413">
</picture>

Translate as you type: write Chinese as usual, the translation follows next to the cursor, and ⌥↩ inserts it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/translation-selection-dark.png">
  <img src="screenshots/translation-selection-light.png" alt="Translation of selected text, with ⌥↩ to replace the selection" width="394">
</picture>

Translate selected text: select a passage in a chat field or document, press the language shortcut, then ⌥↩ to replace it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/panel-quick-menu-dark.png">
  <img src="screenshots/panel-quick-menu-light.png" alt="Quick menu with AI actions, phrases, symbols, frequent words, emoji and settings" width="286">
</picture>

The quick menu keeps AI actions, phrases, symbols and emoji in one place.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="screenshots/settings-translation-dark.png">
  <img src="screenshots/settings-translation-light.png" alt="The Translation page of the settings: target languages and their shortcuts" width="540">
</picture>

The 翻译 (Translation) page of the settings: pick target languages and give each one a shortcut.

More screenshots are in the [screenshots](screenshots/) folder. The app's interface is in Chinese.

## Requirements

- macOS 15 or later
- A Mac with Apple silicon
- We suggest downloading a Hy-MT3 translation model (see "Translation models"). Without one, translation uses what macOS has built in, the Apple on-device model, which needs macOS 26 or later with Apple Intelligence turned on. You can also use your own online translation service (see "Configuration").

## Installation

1. Download `RimeLingo-<version>.dmg` from the [Releases](https://github.com/leaker/rime-lingo/releases/latest) page.
2. Double-click the downloaded file to open it, then double-click the app inside. It is shown as "RimeLingo" when English is among the system's preferred languages and Simplified Chinese is not ahead of it, and as "灵译输入法" otherwise (also when neither language is in the list); the disk image itself is named "灵译输入法" in every language. When macOS asks whether to open an app downloaded from the internet, click "Open".
3. Click "安装" (Install) in the window that appears.

Then pick "RimeLingo" (or "灵译输入法", by the same rule) from the input menu in the menu bar, or press ⌃Space, and start typing.

The installer copies the input method into your own Input Methods folder (`~/Library/Input Methods`) and enables it. It needs no administrator password and no logout. Afterwards you can eject the disk image and delete the downloaded file.

Later versions download and install themselves while the Mac is idle. You do not repeat these steps. To switch to a particular version by hand, download it and do the same; the button then reads "更新" (Update) or "重新安装" (Reinstall).

<a id="manual-install"></a>

<details>
<summary>Manual installation</summary>

For when the installer window reports an error, or you prefer to do it yourself. First read what the installer said (its messages are in Chinese):

- It contains "文件已复制" (the files were copied) or "已安装并启用" (installed and enabled): the app is already in the Input Methods folder. **Skip step 1 and start at step 2.**
- It contains "已恢复为原来的版本" (the previous version was restored): the previous version still works. Click "重试" (Retry), or start at step 1 to put the new version in by hand.
- It says the package is incomplete or damaged ("不完整或已损坏"): download it again; do not copy this one by hand.

Every step can be repeated.

1. Copy `RimeLingo.app` from the disk image to `~/Library/Input Methods/` (in Finder press ⇧⌘G and paste that path); choose "Replace" if Finder asks. `RimeLingo-<version>.zip` unzips to the same app.
2. Open Terminal and run:

   ```bash
   xattr -dr com.apple.quarantine ~/Library/Input\ Methods/RimeLingo.app
   ~/Library/Input\ Methods/RimeLingo.app/Contents/MacOS/RimeLingo --install
   killall imklaunchagent TextInputMenuAgent TextInputSwitcher
   ```

   The last line restarts the system processes that launch input methods; they come back by themselves, and a message that no process was found can be ignored. Logging out and back in does the same if you would rather not run it. If step 1 replaced a version that was already installed, log out and back in once after this step as well.
3. If "RimeLingo" (shown as "灵译输入法" unless English is among the system's preferred languages with Simplified Chinese not ahead of it) is not in the input menu of the menu bar yet, open System Settings › Keyboard › Input Sources › Edit…, click "+", and add it under "Chinese, Simplified".

</details>

## Usage

### Ordinary input

It works like other pinyin input methods: type pinyin, pick a candidate with Space or a number key. Tap either Shift to switch between Chinese and English; to use only one of them, turn the other off on the "中英切换" (Chinese/English) page.

The default scheme, rime-ice, also types the date (`rq`), the time (`sj`), the lunar date (`nl`) and the result of a sum (`cC12*3+4`). For a character you cannot read, type `uU` and the pinyin of its parts: `uUmumu` gives 林. The full list is on the "输入方案" (Schemes) page in Settings.

If a mistyped word has been learned, move to it with the arrow keys and press `⇧ fn ⌫` to delete it.

### Translate as you type

1. In any input field press **⌃⌥⌘E** (to English) or **⌃⌥⌘J** (to Japanese) to turn live translation on. A hint next to the cursor shows the target language and the keys once.
2. Type Chinese as usual. The translation appears next to the cursor and follows your input. Nothing is shown while you are not typing.
3. Press **⌥↩** to insert the translation; if the translation failed, press **⌥↩** again to retry. Press **↩** to insert the Chinese text instead.
4. Live translation stays on, also when you move to another input field. Press the same shortcut again to turn it off, or the shortcut of another language to switch the target. After the Mac restarts or you log in again it is off: press the shortcut once more when you need it. In applications set to start in English (terminals, editors, launchers) and in password managers it does not resume on its own: press the language shortcut there if you want it.

Until you insert the translation you can keep editing the Chinese text: move the cursor with the arrow keys, insert or delete, and the translation updates. When you turn translation off, Chinese text that has not been inserted yet is written to the input field first, so nothing is lost.

If you would rather not remember the shortcut: in versions after 0.2.15, click the input method icon in the menu bar and choose 开启实时翻译 (Turn on live translation). The quick menu, opened by holding ⌥ while typing, has the same switch. In versions after 0.2.16 both menus offer every target language you have added, with or without a shortcut.

The translation view has no buttons; everything is done from the keyboard. English and Japanese are enabled by default. On the 翻译 (Translation) page of the settings you can add other languages and give each its own shortcut.

Translations keep the tone of the source: casual chat between friends stays casual (plain form in Japanese, contractions in English), while work email and other formal text stays polite.

By default the translation is also polished: it reads more naturally, and typos and punctuation slips in the source are fixed along the way. Polishing happens in the same request as the translation, so it does not add any waiting. For a plain, literal translation, turn off 翻译时同时润色 (Polish while translating) on the 翻译 (Translation) page. The switch applies both to translation as you type and to translating selected text.

### Translation models

The 翻译 (Translation) page in Settings offers Hy-MT3, Tencent's open translation model, as a download. It runs on your Mac, does not need Apple Intelligence, and the text you translate does not leave the Mac.

| Model | Download | Recommended memory | Notes |
| --- | --- | --- | --- |
| Hy-MT3 30B | 17.8 GB | 36 GB or more, at least 32 GB | Most accurate, faster than 7B |
| Hy-MT3 7B | 4.36 GB | 16 GB or more | A balance of accuracy and size |
| Hy-MT3 1.8B | 1.91 GB | 8 GB or more | Smallest and fastest, clearly less accurate |

Settings recommends the most accurate one that your Mac has the memory for; the choice is yours. A download can be stopped and continued later, and the model is put to use as soon as it is complete. It is loaded when you start translating, which takes from a few seconds to around twenty and is shown at the cursor, and stopped as soon as you turn translation off, so it uses no memory while you only type Chinese. If you translate often, turn off 开启翻译功能时才启动翻译服务 (Start the translation service only when translation is turned on) in Settings under 翻译 (Translation): the model is then loaded after you log in and stays ready. Once chosen, it translates as you type, translates selected text and serves 翻译 (Translate) in the quick menu; to go back, choose macOS 内置翻译 (macOS built-in translation) in the same place, or 自备接口 (your own endpoint). Models you no longer use can be deleted there.

Hy-MT3 only translates the text as written: 翻译时同时润色 (Polish while translating) has no effect on it.

### Translate selected text

Select text where you can type (a chat field, a document, an editor) and press **⌃⌥⌘E** or **⌃⌥⌘J** (or the shortcut you gave another language). When the translation appears, press **⌥↩** to replace the selection with it, **⌥↩** again to retry after a failure, or **Esc** to close it.

From 0.2.17, when the selected text is already in that language (say **⌃⌥⌘E** on English text), it is translated into Simplified Chinese and the preview is labelled 英语 → 简体中文. With 翻译时同时润色 (polish while translating) on and a translator other than Hy-MT3, the text is polished in place instead.

Selections in read-only content (web page text, PDFs) are not supported.

### Password fields

On the lock screen and in system authorization dialogs RimeLingo hands every key press to the system: what you type is always English, no candidate window appears and no translation starts.

Password fields in applications come in two cases. With an English keyboard such as ABC among your input sources, the system switches to it in a password field by itself. With RimeLingo as the only input source there is no keyboard to switch to, and Chinese may come up in a password field: switch to English before typing the password, or turn on 安全输入时暂停中文 (Pause Chinese during Secure Input) on the 中英切换 page of Settings.

With that turned on, RimeLingo pauses Chinese input while macOS puts Secure Input down to the application you are in: a hint at the cursor says so once, the top of the input menu says so too, and Chinese input comes back when you leave. A terminal with Secure Keyboard Entry on counts as well. From 0.2.19 it is off by default: Secure Input is one state for the whole system, and when a program in the background turns it on, macOS puts it down to whichever application is in front, so ordinary typing gets paused as well.


## Configuration

Click the input method icon in the menu bar and choose "灵译输入法设置…" (RimeLingo Settings). The settings app is in Chinese. The most used sections:

| Section | What it does |
| --- | --- |
| 翻译 (Translation) | Turn live translation on or off; turn 翻译时同时润色 (Polish while translating) on or off (on by default; off gives a literal translation); add, remove and reorder target languages; give each language a shortcut; change the "insert translation" shortcut; download a translation model; choose between Hy-MT3, macOS built-in translation and your own endpoint |
| AI 助手 (AI assistant) | Configure the translation service: the on-device model, or any online service with an OpenAI-compatible API (enter its address and key, then allow text to be sent to it) |
| 输入方案 (Schemas) | Enable, disable and reorder schemas. Full pinyin, a nine-key layout and seven double pinyin layouts ship with the app; from 0.2.17, a new install that goes through the first-run guide enables only the one chosen there, and the rest are enabled here |
| 输入习惯, 中英切换, 模糊音与拼写 | Number of candidates, switching keys, fuzzy pinyin |
| 外观 (Appearance) | Colours, fonts, horizontal or vertical candidates |
| 词库, 自定义短语, 常用语 | Add dictionaries and your own phrases |
| 应用 (Applications) | Set the default Chinese or English state per application |

### Migrating from Squirrel

On the "概览" (Overview) page click "导入鼠须管 / RIME…" (Import from Squirrel / RIME) to bring over your Squirrel schemas and custom configuration. Importing does not change `~/Library/Rime`.

### Where data is kept

- Configuration and dictionaries: `~/Library/RimeLingo/Rime`
- Downloaded translation models: `~/Library/RimeLingo/Models`, left out of Time Machine backups
- Input statistics and the key of your own endpoint: `~/Library/Application Support/RimeLingo`
- Logs: `~/Library/Logs/RimeLingo`, the last 7 days

## Privacy

- With a model on your Mac (Apple's on-device model or Hy-MT3), text does not leave your Mac.
- A translation model is downloaded only after you click 下载 (Download), from Hugging Face or, when that cannot be reached, from ModelScope.
- Text is sent out only if you configure an online service under "AI 助手", and only to the address you entered.
- Input statistics are off by default and stay on your Mac when turned on.
- A log for troubleshooting stays on your Mac for 7 days. It records the applications RimeLingo was used in, the times of key presses and text lengths, never what you type. The developer gets it only when you click "发送诊断信息…" (Send diagnostics) on the "概览" (Overview) page, and the server deletes it after 30 days; the description you enter is also forwarded to the developer through Telegram. To turn the log off, clear "保留最近 7 天的诊断日志" (Keep a diagnostic log for 7 days) on the "概览" page; the existing diagnostic log is then removed, while the engine's own run log is still kept for 7 days. Version 0.2.15 and earlier have no such switch: run `defaults write com.leelib.inputmethod.rimelingo RimeLingoDebugLog -bool NO` in Terminal and log in again.

## Updates and removal

- **Updates**: RimeLingo checks for a new version once a day, verifies its signature and installs it while the Mac is idle. You can turn this off on the "概览" (Overview) page.
- **Removal**: remove 灵译输入法 in System Settings › Keyboard › Input Sources, then delete `~/Library/Input Methods/RimeLingo.app` (these folders are normally hidden: in Finder press ⇧⌘G and paste the path). To remove your data as well, delete `~/Library/RimeLingo` (downloaded translation models are in there too), `~/Library/Application Support/RimeLingo` and `~/Library/Logs/RimeLingo`; preferences and caches are `com.leelib.inputmethod.rimelingo.plist` and `com.leelib.rimelingo.settings.plist` in `~/Library/Preferences`, and the folders `com.leelib.inputmethod.rimelingo.installer` and `com.leelib.rimelingo.settings` in `~/Library/Caches`.

## Troubleshooting

**In one application RimeLingo is greyed out in the input menu, selecting it does nothing, or switching to that application changes the input source back to ABC or another one**

That application was already open before RimeLingo was installed and still remembers the old list of input sources. Quit it completely (⌘Q) and open it again. For web apps made with Safari's "Add to Dock", quit all of them and open them again.

If many applications behave like this, log out and back in once, or restart the Mac; that sets all of them right.

**In System Settings › Keyboard › Input Sources the RimeLingo row has no name or icon and cannot be added**

Quit System Settings completely (⌘Q) and open it again. If that does not help, log out and back in once.

**RimeLingo can be selected but typing produces nothing**

Run this line in Terminal, or log out and back in once:

```bash
killall imklaunchagent TextInputMenuAgent TextInputSwitcher
```

## License

See [LICENSE](LICENSE).

## Acknowledgements

RimeLingo is based on [AIME](https://github.com/zoolapp/aime) (© 2026 ZOOL LLC, MIT License); the settings app and most of the input method's basic features come from that project. The input engine is [RIME](https://rime.im). The translation model you can download is Tencent's [Hy-MT3](https://huggingface.co/tencent/Hy-MT3-7B), run by [MLX](https://github.com/ml-explore/mlx-swift) from files converted by [Xylolabs](https://huggingface.co/Xylolabs). Thanks to the authors and contributors of all of them.
