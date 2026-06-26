# Rize (clone) — automatic time tracker for macOS

A native macOS menu-bar time tracker inspired by [Rize](https://rize.io). It
automatically records which **app** you use and which **browser tab/website** you
view — including **Zen** and other Firefox-based browsers — categorizes the time,
and shows it on a Rize-style dashboard.

Built as a dependency-free native Swift app (SwiftUI + AppKit). No accounts, no
cloud — all data stays in a local SQLite file.

---

## Features

- **Automatic app tracking** — samples the frontmost app every few seconds.
- **Browser tab tracking**
  - Chrome / Brave / Edge / Arc / Vivaldi / Safari → via AppleScript (exact URL + title).
  - **Zen / Firefox / LibreWolf / Floorp → via the Accessibility API** (reads the
    address bar, because Firefox-family browsers don't expose tabs to AppleScript).
- **Categorization & productivity** — apps and domains map to categories
  (Software Development, Communication, Social Media, …) each rated Productive /
  Neutral / Distracting. Override any app or site from the **Apps & Sites** tab.
- **Dashboard (Today)** — productivity score ring, tracked time, focus time,
  activity-by-hour chart, category breakdown, top apps, top websites.
- **Timeline** — chronological blocks of your day.
- **Day navigation** — browse any past day.
- **Menu-bar app** — lives in the menu bar with today's tracked time; quick stats
  and pause/resume from the menu.

## The "no silly mistakes" engine

Time is **never** counted while you're away. Three independent safeguards:

1. **OS events** — listens for system sleep/wake, screen lock/unlock, screensaver,
   and display sleep. Tracking pauses instantly and the open segment is finalized
   at the moment you stepped away.
2. **Hardware idle** — uses system-wide HID idle time; after the idle timeout
   (default 120s of no keyboard/mouse) tracking pauses, so leaving the Mac on
   never inflates your numbers.
3. **Wall-clock gap guard** — if far more time elapsed between samples than the
   sample interval (e.g. the Mac slept and a sleep event was somehow missed), the
   gap is discarded rather than attributed to whatever app was last in front.

This directly addresses the "tracks time while the Mac is asleep because I never
shut it down" problem.

---

## Build & run

Requires the Swift toolchain (ships with Xcode Command Line Tools). No Xcode
project, no SwiftPM dependencies — it compiles directly with `swiftc`.

```bash
./run.sh           # build (release) + launch
./build.sh debug   # just build a debug bundle into dist/Rize.app
```

The app is ad-hoc signed and bundled at `dist/Rize.app`. To keep it running all
the time, copy it to `/Applications` and enable **Launch at login** in Settings.

## Permissions (one-time)

Open the app → **Settings → Permissions**:

- **Accessibility** — required to read window titles and Zen/Firefox tab URLs.
  Click **Request**, then in System Settings → Privacy & Security → Accessibility,
  enable **Rize**.
- **Automation** — the first time tracking reads a Chrome/Safari/Arc tab, macOS
  asks for Automation permission. Click **Allow**.

> Note: because the app is ad-hoc signed, re-running `build.sh` produces a new
> signature, so macOS treats it as a "new" app and the Accessibility grant resets.
> After a rebuild: open System Settings → Privacy & Security → Accessibility, and
> if **Rize** is already listed, **toggle it off and on** (or select it, press –,
> then click Request again) so the new build is trusted. For day-to-day use, build
> once, move `Rize.app` to `/Applications`, and grant permission there — then you
> never have to touch it again.

## AI intent-aware categorization (optional)

Static rules only know apps/domains. The AI layer categorizes by **what you're
actually doing** — the (app + window title + URL) — and assigns a category, an
**intent** (Building, Learning, Entertainment, …), and a productivity rating. The
same site can land in different intents over time: a YouTube tutorial → Learning
(productive), a meme reel → Entertainment (distracting).

- **Off by default.** Enable in Settings → *AI categorization*.
- **Provider:** **Claude · Haiku** via your local `claude` CLI (uses your Claude
  Code subscription — no API key), or **DeepSeek** (paste a key; stored in Keychain).
- **Runs** automatically every few minutes + a manual **Categorize now** button.
- **What's sent:** only app names, window titles, and URLs of *unclassified*
  activity — never page content. A **deny-list** lets you exclude sensitive
  apps/sites entirely.
- **Caching:** each distinct (domain+title) or app is classified once and cached
  (`ai_cache` table), so cost stays in the cents/month range.
- **Learning:** one-tap reclassify in *Apps & Sites* is remembered and always wins
  over the AI.

> The Claude-CLI path requires `claude` to be installed and logged in (it is, if you
> use Claude Code). If it returns an auth error on your machine, switch the provider
> to DeepSeek.

## How time is counted (no double-counting)

Every moment is stored as exactly **one** segment. When you're in a browser, that
segment records *both* the app (Zen/Safari/…) **and** the website. So:

- **Total tracked** counts each second once — browser time is never added twice.
- **Categories** count each segment once, categorized by the **website's** domain
  (domain rules win over app rules), e.g. time on github.com → Software Development.
- **Top apps** shows the browser with its *total* browsing time.
- **Top websites** is a *drill-down* of that same browser time, split by domain.

In other words the website list is a breakdown of the browser-app time, not an
extra amount on top. (Don't mentally add "Safari 1h" + "github.com 30m" — the
30m is part of that 1h.)

## Private / incognito windows

Tracked the same as normal windows:
- Zen/Firefox → the page's `AXWebArea` exists in private windows too, so the URL is read.
- Safari private / Chrome incognito → AppleScript reads those windows by default.

## Data

Stored locally at:
`~/Library/Application Support/RizeClone/rize.sqlite`
(Settings → Data → Reveal in Finder.)

## Project layout

```
Sources/Rize/
  main.swift            # AppKit entry point
  AppDelegate.swift     # menu-bar item + dashboard window
  Core/
    Models.swift        # data types & view models
    Database.swift      # SQLite wrapper (system libsqlite3)
    Categorizer.swift   # app/domain → category + productivity (+ user overrides)
    SystemState.swift   # sleep / lock / screensaver / idle detection
    BrowserInspector.swift # AppleScript + Accessibility tab readers
    ActivityMonitor.swift  # the sampling engine
    Stats.swift         # aggregation → DayStats
  UI/                   # SwiftUI dashboard (Theme, Components, views, RootView)
```
