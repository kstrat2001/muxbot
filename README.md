# Mux Bot

Mux Bot: the friendly, free, open-source app for [darkmux](https://github.com/kstrat2001/darkmux). iOS and macOS.

Your own AI bots, running on your Mac. Give each project a bot, tell it what you want, tap Approve, and watch a model on your own Mac make the change, with a live preview beside the chat. Every change has Undo, and nothing runs until you approve it.

> [!IMPORTANT]
> Mux Bot is provided as is, with no warranty, and you use it at your own risk. Any trading in it is simulated and is not financial advice. The authors take no responsibility for trades you make or money you lose. Read the [disclaimer](DISCLAIMER.md).

## Build it yourself

Mux Bot isn't on the App Store. For now you build it from this repo with Xcode.

### You'll need

- A Mac with Apple silicon, on macOS 26. With Apple Intelligence turned on, the bots answer on device.
- [darkmux](https://darkmux.com) 5.16 or later (`brew install kstrat2001/tap/darkmux`) and a model engine it can run: LM Studio, Flint, Tensorfold or another local server. darkmux's guide covers setting one up.
- Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

### 1. Set up darkmux and start its app connection

```bash
darkmux init           # first time only: writes darkmux's config and picks a model
darkmux client serve
```

`darkmux client serve` listens on `127.0.0.1` only. Leave it running in that Terminal window; if it stops, Mux Bot says darkmux isn't answering.

### 2. Build and run the app

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set your DEVELOPMENT_TEAM
xcodegen generate
open MuxBot.xcodeproj
```

Run the MuxBot scheme on "My Mac". iCloud sync is off unless you turn it on in `Local.xcconfig` (see the example file; it needs a paid Apple Developer account).

### 3. Pair

Choose **Pair with darkmux**. darkmux shows an Allow dialog on the Mac: check that the code matches and click Allow. darkmux remembers a build signed by your team, so it won't ask again. Then ask Mux Bot, the octopus, to "check my setup", or start a project: a website, a book, or a repo you already have.

## License

[MIT](LICENSE). See also the [disclaimer](DISCLAIMER.md).

## Website

`site/` is the landing page at muxbot.darkmux.com: one plain HTML file and its images, with no build step. Open `site/index.html` in a browser to see it. A merge to `main` that touches `site/` publishes it through GitHub Pages (`.github/workflows/pages.yml`).
