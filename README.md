# Chess Alarm

An iPhone alarm you can only turn off by solving a chess puzzle. Free to build and install from Windows.

You need an iPhone on iOS 26 or later, a USB cable, a GitHub account and an Apple ID.

## 1. Build it on GitHub

1. Unzip this project on your PC.
2. On GitHub, make a new repository called `chess-alarm`. Private is fine.
3. Click **uploading an existing file**. Open the unzipped `ChessAlarm` folder, select everything inside it, including the `.github` folder, and drag it in. Click **Commit changes**.
4. Open the **Actions** tab. **Build app** starts by itself.
5. When it finishes with a green tick, open it and download **ChessAlarm** at the bottom. Unzip that to get `ChessAlarm.ipa`.

If it fails with a red cross, open the run and copy the error text back to Claude.

## 2. Put it on your iPhone

1. Install Sideloadly from sideloadly.io. It asks for the versions of iTunes and iCloud from Apple's website, not the Microsoft Store ones.
2. Plug in your iPhone and tap **Trust**.
3. Drag `ChessAlarm.ipa` into Sideloadly, enter your Apple ID and click **Start**. A spare Apple ID works too, if you'd rather not use your main one.
4. On the iPhone, open **Settings > General > VPN & Device Management**, tap your Apple ID and trust it.
5. Turn on **Settings > Privacy & Security > Developer Mode**. The phone restarts.
6. Open Chess Alarm and allow alarms.

**Every 7 days** the free signing runs out and the app stops opening. Install it again the same way, over the top, without deleting it. Your alarms and sounds stay. Sideloadly can also refresh it for you when your PC is on.

## 3. Test it before you trust it

1. In the app, tap the gear, then **Ring a test alarm in 20 seconds**, and lock your phone.
2. Press **Stop** without solving. It should open the app, or ring again in about a minute.
3. Add your own sound, pick it for an alarm a minute or two away, and lock the phone. Check that it plays your sound and not the default one.
4. Leave an alarm alone for 6 minutes, to check it keeps ringing when the 5-minute backup starts.

Keep a normal Clock alarm set as well until it has worked for a few mornings, and around each 7-day reinstall.

## 4. Block your other apps

The steps are in the app, under the gear. They use a Shortcuts automation: when you open a chosen app with an alarm unsolved, it sends you back to the puzzle.

## How it behaves

- Once the app is open, the sound loops until you solve the puzzle, even if you go to the Home Screen. It gets quieter for 20 seconds after each tap so you can think.
- Force-closing the app brings the alarm back within about 90 seconds.
- Three wrong moves gives you a new puzzle.
- An unsolved alarm gives up after an hour.
- In the app, the sound uses your media volume. The alarm on the Lock Screen uses the ringer volume.

## Changing things

- Timings: the top of `WakeLogic` in `Sources/Model.swift`
- Puzzles: `Resources/puzzles.json`

Chess piece images by Colin M.L. Burnett, used under the BSD licence.
