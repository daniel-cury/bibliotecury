# Kindle do Daniel

*Em português: como meu Kindle foi desbloqueado e ligado a este site. Os arquivos desta pasta são tudo o que roda nele e no computador.*

How I turned a jailbroken **Kindle Paperwhite (11th gen)** into a clean, distraction-free reader that keeps this site ([bibliotecury](https://daniel-cury.github.io/bibliotecury/)) up to date by itself. Everything that runs on the Kindle and on the laptop is in this folder, so you can copy it for your own Kindle.

> ⚠️ Jailbreaking is at your own risk, and the method depends on your exact model and firmware. Check a current guide for your device before doing anything (I used the guides at [kindlemodding.org](https://kindlemodding.org)). This setup was made on a Paperwhite 11 with firmware 5.19.2.

## What it does

**On the Kindle ([KOReader](https://github.com/koreader/koreader) plus one add-on, `2-kindle-do-daniel.lua`)**
- **Home screen dashboard:** the date and time as the title, "Kindle do Daniel" in a graffiti font, and a stats line, **"X de Y livros lidos · N págs/semana"**.
- **Genre shelf:** tap "livros lidos" to see every book as a spine, grouped by genre like on the site, with a tab per genre. Read books are filled in their site color (in grey) with a dot; unread books are white. Tap a spine to open the book.
- **Pages-per-week chart:** tap "págs/semana" for the last 12 weeks.
- **Books read** counts Amazon's own read marks, books marked finished in KOReader, and books marked read on the site, each book once.
- **List view:** cover, big title, small author, sorted by the last time you read each book in either reader.
- **Amazon books inside KOReader:** books bought on Amazon or sent with *Send to Kindle* (KFX files that KOReader can't open) get a **shortcut EPUB** with their cover. Tapping it closes KOReader and opens the book in Amazon's reader, so **reading progress syncs with the Kindle app on the phone** (Whispersync). New arrivals get their shortcut automatically.
- **Automatic time zone:** when Wi-Fi connects, the Kindle looks up the time zone of the connection (ipapi.co, with ip-api.com as backup) and sets it system-wide.
- **Better defaults:** PDFs open in reflow mode (the text is laid out again for the 6" screen). A two-finger swipe left opens the brightness and warmth panel; inside a book, two fingers up opens the book map and two fingers down opens the page browser.

**On the laptop (`kindle-sync`, every night at 22:00)**
- Reads over SSH which books are finished on the Kindle.
- Creates a site entry for each new one (title, author, year, pages, cover, colors, genre) using the site's own `importar.py`, with "lido:" set to the month it was last opened. The review is left empty to fill in later.
- Adds a **"Passagens grifadas"** section with 2 or 3 highlights per book (complete sentences, spread over the beginning, middle and end), from Amazon's *My Clippings* and from KOReader.
- Commits and pushes to GitHub, which publishes the site.
- Sends the genres and spine colors back to the Kindle, so the shelf always matches the site.

## How it's connected

```mermaid
flowchart LR
    subgraph K["Kindle (jailbroken)"]
        KO["KOReader + add-on<br/>dashboard · genre shelf · shortcuts"]
        AR["Amazon's reader"]
        DB[("cc.db<br/>Amazon library + read marks")]
        TZ["autotz.sh"]
        KO -- "reads" --> DB
        KO -- "shortcut opens" --> AR
        AR -- "writes" --> DB
        KO -- "starts on Wi-Fi" --> TZ
    end
    L["Laptop<br/>kindle-sync (22:00 daily)"]
    GH["GitHub repo<br/>→ GitHub Pages site"]
    AMZ["Amazon cloud"]
    P["Kindle app (phone)"]
    IP["ipapi.co"]
    L -- "SSH over Wi-Fi: read books, highlights" --> K
    L -- "genres + colors for the shelf" --> K
    L -- "git push: new books, highlights" --> GH
    GH -- "git pull" --> L
    AR <-- "Whispersync: page you're on" --> AMZ
    AMZ <--> P
    AMZ -- "Send to Kindle / purchases" --> DB
    TZ -- "which time zone?" --> IP
```

## Files

| File | Goes to | What it is |
|---|---|---|
| `koreader/patches/2-kindle-do-daniel.lua` | Kindle: `koreader/patches/` | The add-on: everything KOReader does above. Plain Lua, commented. |
| `koreader/autotz/autotz.sh` | Kindle: `koreader/autotz/` | Sets the time zone from the internet connection. |
| `computer/kindle-sync` | Laptop: `~/.local/bin/` | The nightly sync (Python 3, no extra packages). |
| `computer/config.example` | Laptop: `~/.config/kindle-sync/config` | Kindle IP and SSH password, books folder, site folder. Keep it private. |
| `computer/askpass.sh` | Laptop: `~/.config/kindle-sync/` | Gives the SSH password to `ssh` from the config. |
| `computer/systemd/*` | Laptop: `~/.config/systemd/user/` | Runs the sync at 22:00, retrying every 15 min until 23:00. |
| `tools/clippings.py` | (run once) | Turns *My Clippings.txt* into one highlights file per book. |

## Setting it up

**1. Jailbreak and protect it**
- Jailbreak with the method for your firmware (mine: *SpiderCat*). Back up the Kindle's USB storage first.
- Install **Jobman** and turn on **update blocking**. A firmware update is what usually removes a jailbreak.
- Turn on **SSH over Wi-Fi** in Jobman. It shows the IP address and password.

**2. KOReader**
- Install KOReader (I installed it with KPM).
- Put your books in one folder (mine: `/mnt/us/Livros`) and set it as KOReader's home folder.
- File browser: *list* view with covers (mosaic also works), sort by **"lidos recentemente (KOReader + Amazon)"**. That sort option is added by the add-on.

**3. The add-on**
- Copy `2-kindle-do-daniel.lua` to `koreader/patches/` and restart KOReader.
- Change the constants at the top to make it yours, for example `TITLE_TEXT`.
- Title font: [Sedgwick Ave Display](https://fonts.google.com/specimen/Sedgwick+Ave+Display) (free, OFL) in `koreader/fonts/custom/`. Without it, the default font is used.
- To turn it off, delete the file and restart KOReader.

**4. Automatic time zone**
- Copy `autotz/` to `koreader/autotz/`.
- Add the zone files: from a Linux computer, copy `/usr/share/zoneinfo/{Africa,America,Antarctica,Arctic,Asia,Atlantic,Australia,Europe,Indian,Pacific,Etc}` into `koreader/autotz/zoneinfo/`, using `cp -rL` (the Kindle's storage doesn't support links). That's about 2 MB.

**5. Sync with a site (optional)**
- The site is this repo: a `livros/` folder with one `.js` file per book and `importar.py` to create entries from book files. `kindle-sync` relies on both, so fork this repo or adapt the script.
- Install `kindle-sync`, the config and the systemd units, then:
  ```
  systemctl --user daemon-reload
  systemctl --user enable --now kindle-sync.timer
  kindle-sync --teste      # dry run: shows what it would add
  ```
- `EXTRA` at the top of the script sets genres for Kindle books that aren't on the site.

## Things to know

- **A sleeping Kindle turns Wi-Fi off,** so the nightly sync only works if the Kindle is awake at some point between 22:00 and 23:00.
- **Whispersync only works in Amazon's reader,** which is why Amazon books open there through the shortcuts. Your own EPUBs read in KOReader don't sync to the phone app.
- **The sleep-screen picture** set in KOReader only shows when you sleep the Kindle *inside* KOReader. Amazon's screens keep Amazon's sleep screen.
- **"Last opened" isn't always "finished":** the read month comes from the last time the book was opened in Amazon's reader.
- KOReader rewrites its settings when it closes. That's why the add-on applies its default settings once at startup instead of editing the settings files.
