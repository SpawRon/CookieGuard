# Changelog

## 3.2.0 — 2026-11-28

### Far fewer false alarms
Measured on a real month of the guard's own log (8,751 events in November): nearly all of the
noise came from the rules below.

- **Unsigned programs**: a missing signature on its own is now a note, not a warning. ffmpeg,
  yt-dlp, a Python venv, games and most open-source tools were "suspicious" on every launch.
  A signature check that fails to run (file busy, catalogue unreachable) is "could not check",
  not "invalid signature".
- **CRITICAL needs behaviour**: signature, folder and file age can raise a warning at most.
  CRITICAL now takes something the program *does*: an encoded command, a disguise as a system
  process, a script launched by Office or the browser.
- **Downloads** means the downloaded file or the archive unpacked next to it. Projects kept deep
  inside `Downloads` (`Downloads\project\node_modules\…\esbuild.exe`) no longer count as
  "launched straight from Downloads".
- **Seen once is enough**: the same unchanged file raises its alert once per 30 days, and the
  same program reaching the same exfiltration host once per 7 days. The memory lives in
  `state\repeat.json` and survives restarts. A replaced file has a different size or write time
  and alerts again.
- **Own child processes**: Electron, NW.js and PyInstaller programs that start copies of
  themselves are judged once, by the root process.
- **Inno Setup**: the installer's own helper in `Temp\is-XXXXX.tmp\` is no longer CRITICAL.
- **DPAPI**: the .NET servicing tool `ngen.exe` removing the native image
  `System.Security.Cryptography.ProtectedData.ni.dll` after a Windows update is no longer
  "decrypting DPAPI from the command line". A `.dll` path in a command is not a call.
- **Cookie copies**: a browser profile that the browser created itself in `Temp` (Playwright,
  headless renders, tests) is not a "copy of the cookie database". A copy is recognised by its
  timestamps: written earlier than created, or older than its own folder.
- **Debug port**: `--user-data-dir=X about:blank` was read as the folder `X about:blank`,
  which never exists, so every such launch looked like a wiped profile. A launch on a fresh empty
  profile is now only counted on the agent tile; a reused automation profile is one note a month.
- **Network**: connections to `127.0.0.1` / `::1` are not "going online". The antivirus checking
  links is not an exfiltration channel.
- **Empty process path**: a just-started process sometimes comes without its image path; it is
  now read again instead of being called "hiding its image".

### Trust that sticks
- **The guard sees a new trust at once.** It kept the trust list cached for its whole life, so
  a program marked trusted in the window kept alerting until the guard restarted.
- **"Trust" on an unsigned program** now offers "this file, whoever launches it" first. The old
  first option was "ffmpeg launched by node.exe", and ffmpeg kept alerting when bash started it.
- **"Only this file" checks the fingerprint**, as it says. It used to match the path alone, so a
  replaced file stayed trusted. The guard's fingerprint cache now follows file size and write
  time too.
- **"Everything Claude starts"** also covers a process whose path could not be read.

### Storage
- Evidence is saved for alerts only, not for notes (12,000 of 14,000 files were notes).
- Once a day the guard removes evidence older than 45 days or beyond the newest 3,000, text logs
  older than 90 days and event history older than 12 months.

### Earlier, unreleased in 3.1
- **Findings → Audit**: an antivirus or the Windows Search indexer reading `Local State` or the
  cookie database is no longer CRITICAL. ESET, Defender, Kaspersky, Avast, AVG, Bitdefender and
  Malwarebytes are recognised by process name *and* a valid signature from that vendor.
- **Findings → Autorun**: CookieGuard's own `Watcher` and `Watchdog` tasks are no longer CRITICAL.
  They are recognised by the exact command line pointing at this installation; anything added to it
  still raises the alarm.
- **Monitor → debug port**: one row per browser launch instead of one per Chrome child process
  (a single headless render produced dozens). A browser with a debug port on a fresh, empty
  profile — automated tests, Playwright, page renderers — is now a note. A profile whose cookie,
  password or key files were copied in (written earlier than created) is CRITICAL, like your real
  profile; a reused automation profile stays a warning.

## 3.1.0 — 2026-10-16

### Faster
- The window opens instantly and no longer freezes for 4–5 seconds after it appears. Slow system
  queries (antivirus, protection parts, DNS, guard task, watched files) now run in a background
  thread, and the first paint uses a snapshot from the previous run (`state\probe-cache.xml`).
- Opening **Protection** takes ~30 ms instead of 1.6 s.
- The app's own C# helpers are compiled once and cached in `cache\` instead of on every launch.
  A cached library only loads if its owner is Administrators, SYSTEM or the current user.

### Ad blocker
- **Choose filter lists**: EasyList, RuAdList, EasyPrivacy, Peter Lowe (default), plus AdGuard Base,
  AdGuard Russian, Fanboy's Annoyance and Anti-Adblock. **Your own list by URL** (https only).
- **Generic hiding rules** (`##.ad-banner`, about 13,000 in the default lists) now work. A page
  reports its class and id names, and gets back only the matching rules.
- More rule options are converted: `$redirect`, `$all`, `$denyallow`, `$method`, `$generichide`,
  site exceptions `#@#`.
- Room for 4 × 29,000 network rules instead of 29,000.
- **Self-update**: the app syncs the extension folder on every start and stamps a build. The
  extension checks the stamp every minute and reloads itself.

### Icon
- New icon drawn per size: crisp at 16 px in the tray and on the taskbar. Classic bitmap frames
  up to 64 px, PNG at 256 px. The tray loads the 16 px frame instead of shrinking the 32 px one.

### Repository
- Window markup moved to `ui\*.xaml`, C# helpers to `lib\native\*.cs`, and the English dictionary to
  `lib\lang\en.tsv`. Each now lives in its own format instead of inside PowerShell strings.
- Scripts moved to `scripts\`, and `УСТАНОВИТЬ.cmd` renamed to `Setup.cmd`. Installed copies migrate
  on their own: on first start the app points both scheduled tasks and the uninstall entry at
  `scripts\` and removes the old root copies.
- English README, Russian README and full manual in `docs\GUIDE.ru.md`, changelog, security policy,
  issue templates, CI.

## 3.0 — 2026-10-16
- Protection 3.0: one switch for everything, tiles with live state, **Fix all**.
- Watch agents, network checkpoints, AppData map.
- `hosts` audit with author and line-by-line diff; shadow path.
- English interface.
