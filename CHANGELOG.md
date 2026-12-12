# Changelog

## 4.4.0 — 2026-12-12

### A consistent interface across CookieGuard
All 16 pages and five dialogs now share the night landscape, lavender controls and
typography introduced on Home. The owl stays on Home. A different symbol marks each
section, from Protection to the Windows settings.

- Hover highlights follow the rounded corners of each control. Keyboard focus stays
  visible, and selected rows remain highlighted when you move to an action.
- Tables give more space to long names and paths. Hover over shortened values to read
  them in full. At narrow widths, scroll across the table to reach other columns.
- Quarantine separates permanent deletion from Restore. The confirmation remains in place.
- Switches show their current state even with animations off. Page and panel transitions
  respect the existing reduced motion setting.

The redesign keeps the existing protection rules, quarantine, and Windows controls.
Both Russian and English are supported.

## 4.3.0 — 2026-12-12

### See the last 16 minutes on Home
Home shows the guard's current status next to the new owl illustration. Select a warning
or critical event on the timeline to open its Monitor entry. When events are close together,
the marker opens the latest critical event in the group, or the latest warning if there
are no critical events. A separate marker opens the results of your last manual system
scan if it finished in this window within the last 16 minutes.

Home also links directly to the latest alert, Quarantine and Windows settings. All 16 pages
remain available in English and Russian.

### Guard status and installation
- Home and the tray flag a delay when the guard still sends a heartbeat but hasn't finished
  a pass in over 15 minutes.
- The Windows installer reads the app version directly, so new installations show the
  correct version in Windows.

## 4.2.2 — 2026-12-06

### The guard repairs itself; the «Fix» button is gone
«The guard is silent» and two red tiles — «Guard runs the current version» and «Network and shadow
path» — kept coming back, and «Fix» failed every time with the same error. All three causes were in
CookieGuard itself:
- **The «alive» mark was written by the guard's loop between passes.** The first pass after a start
  took up to four and a half minutes, the mark went stale after ninety seconds, and the window called
  a working guard silent. A separate thread now writes the mark every 15 seconds, so it only means
  «the process is alive». The same line carries the loop's current stage: the page shows «guard busy:
  sweeping databases and logs · 40 s», which is not a fault.
- **The watchdog never restarted anything.** It started a task that was already marked as running.
  It now stops the task, ends the guard process and starts it again — when there is no «alive» mark,
  when a loop pass has not finished for 15 minutes, or when the guard has run old code for more than
  three minutes after an update. At most once every three minutes, and never a guard started less
  than two minutes ago. A removed or disabled guard or watchdog task is put back.
- **«Fix» itself was broken.** The window passed `-AutoNeutralize` to the script as a plain string,
  and PowerShell rejected it as a positional argument. The same bug stopped «Permanent protection» with
  auto-quarantine from turning on, and the admin path of the option switches passed the parameter
  name as its value. Arguments are now passed by name, both in place and through the UAC prompt.

The window with administrator rights now does the watchdog's job in the background, without prompts,
and says «The guard repaired itself» when it did something. Parts that are switched off are returned
by the guard within a minute; the window asks it to do that at once.

## 4.2.1 — 2026-12-06

### CookieGuard lives in the tray
The guard runs as SYSTEM in session 0, where a tray icon and pop-up alerts never reach the screen.
Since 3.1 its icon was drawn where nobody could see it, and alarms with the window closed passed in
silence. Now a small tray process runs for the signed-in user (task «CookieGuard Tray», at sign-in, no
admin rights):
- the shield in the tray says whether protection works; a yellow dot means the guard has stopped
  answering, a red dot means an alarm you have not opened yet;
- the guard's alarms appear as Windows notifications again (the guard leaves them in
  `state\notify.jsonl`, the tray shows them);
- a click opens the window, or brings the open one forward without a second admin prompt;
- Windows 11 hides new icons under the arrow; CookieGuard is put on the taskbar once, and your own
  choice is never overridden after that.

### Its own taskbar button and the real icon
- The window lived in `powershell.exe`, so the taskbar called it «Windows PowerShell», and with two
  windows the shared button showed a blank icon. The window now carries its own name, icon and
  relaunch command: the button reads «CookieGuard», shows the shield, and pinning it starts
  CookieGuard.exe.
- A second launch brings the open window forward instead of opening another one.
- The title bar shows the same shield as the program icon and the GitHub page; it was a separate
  purple drawing.

### No Terminal window from background tasks
On Windows 11 with Terminal as the default console, `powershell -WindowStyle Hidden` started by the
Task Scheduler opened a Terminal window for as long as the script ran. The tray and the ad-block list
updates now start through `conhost --headless`, with no window at all. The monitor and the autostart
check recognise these exact command lines as CookieGuard's own.

## 4.2.0 — 2026-12-06

### Every alert is checked on VirusTotal, on the thing that matters
With a VirusTotal key, the guard no longer waits for a button. Every warning and alarm is checked
automatically, and the check starts by working out **what belongs to what**. `powershell.exe`,
`rundll32.exe` or `node.exe` are system or signed files: VirusTotal would truthfully call them clean,
because the danger is what they run. So the guard checks:
- the script or library a system process was running (`-File x.ps1`, `rundll32 x.dll,…`,
  `node server.mjs`, `cmd /c …`, `mshta`/`regsvr32` addresses);
- addresses from the command line, including ones hidden in Base64, with `?parameters` removed
  because they can hold keys;
- the program that started it all, when that program is unsigned or is itself a script;
- a foreign module inside the browser, or the site a program talked to.

The alert shows which file was checked and why the system file itself was not. Requests run one at
a time in a separate background process, within the free key's limits (4 a minute, 480 a day), so
the guard never waits on the network. If VirusTotal calls the file malicious, a second alert names
the chain: what started it and what it ran. A "clean" answer never cancels a red alert.

**Unknown files are uploaded in full**, because otherwise VirusTotal has nothing to check: only
programs and scripts up to 32 MB, only from alerts; never browser data, documents, databases or
archives; never a script that seems to contain a key or a password or a file inside your own git
project; the launching script (often your own code) only on a red alert. An address whose path
looks like a token (webhooks, bot links) is checked by its domain only. Uploaded files are visible to VirusTotal's members, so both
switches are in **Settings**: **Автопроверка тревог** and **Отправлять неизвестные файлы**. Manual
checks still send only the SHA-256.

### Versions are released
Every new version is now published as a GitHub Release (`vX.Y.Z`, a zip and its SHA-256, notes from
this changelog), only after all checks pass. The **Update** button installs the latest release
instead of whatever is newest on the main branch, and never offers an older release over a newer
copy.

## 4.1.3 — 2026-12-06

### No "unsigned module inside the browser" from someone else's process
The check for foreign libraries inside the browser takes the list of browser processes and then
reads each one's modules. Windows answers by process number, and Chrome keeps a hundred processes
that open and close all the time. When a tab closed while the check was still running, its number
could go to a new program, and that program's modules were reported as if they were inside
Chrome. That is how Git's `bash.exe` and its `msys-2.0.dll` showed up as "Браузер". The check now
looks at a process only when its file and its main module are the same browser it listed.

## 4.1.2 — 2026-12-05

### PowerShell in Base64 is judged by what is inside
Programs written in Node, VS Code and Claude Code start PowerShell with `-EncodedCommand` just to
avoid quoting trouble. The guard used to call every such start a suspicious process: Base64 (+38),
`-NoProfile -NonInteractive` (+18) and "no path to the file" (+25) when the process had already
finished, which adds up to an alarm for a script that only listed processes. Now the guard decodes
the command and reads it with PowerShell's own parser:
- a script that only reads and prints (process lists, dates, file names, JSON) is a note, and the
  note names its commands;
- anything else keeps the old weight, and the checks for downloads, `IEX`, a second hidden layer
  and cookie or password files now see through the Base64, so a hidden download no longer gets
  past them;
- `-NoProfile -NonInteractive` alone weighs little, a hidden window still counts in full;
- a process that ended before it could be examined is "path unknown", not "hides its image".

Replayed on this month's real alerts: no new alarms, one fewer warning.

## 4.1.1 — 2026-12-05

### No false alarm when a screenshot tool cleans up
Tools that render pages to pictures start Chrome with a throwaway profile in Temp and delete it
seconds later. If the guard found that profile's *Login Data* just before the folder was deleted, it
could no longer see the browser's own files next to it and raised **a copy of a cookie database
outside the browser folder**, with a size of 0 KB and the date 31.12.1600 (the date Windows gives
for a file that no longer exists). A file that disappears together with its browser profile
(`…\Default\…`, `…\Profile N\…`) is now left alone. A loose copy that gets deleted is still
reported, and the alarm now says the file is already gone instead of showing a fake size and date.

## 4.1.0 — 2026-12-04

### Hide any ad yourself
The ad blocker (extension 1.3.1) gets a right-click item, **Hide this element**, and the same
button in its popup. It works on any site and inside frames:
- the panel offers three rules: only this block, all blocks like it, or blocks with an ad label
  («Реклама», «Соцреклама», "Sponsored" and others), each with the number of blocks it hides;
- **Bigger** / **Smaller** walk up and down the page, the rule text can be edited by hand, and a
  rule that would hide more than 40 blocks is flagged before saving;
- an option also stops loading anything from the ad's own server;
- **Undo** right after saving, and the popup lists everything you hid on the site, each with
  **Show again**.
Rules are kept with your own list and survive updates.

### Yandex, and Yandex Mail in particular
Lists write Yandex rules for every Yandex domain at once (`yandex.*`, `mail.yandex.*`), and so far
the builder threw all of them away, along with every "smart" rule that finds an ad by its text.
Both now work: a new engine in the extension runs the AdGuard and uBlock smart rules
(`:has-text`, `:upward`, `:matches-css`, `:remove` and others) and re-checks the page as letters
scroll in, so a reused row is shown again once it stops being an ad. *AdGuard Russian* is now on by
default. Built-in rules for Yandex Mail hide the banner above the letters, the ad column on the
right and the Алиса Про offer; they rely on Yandex's own test ids and links, not on class names
that change with every release.

## 4.0.0 — 2026-12-02

### New look
The whole window is drawn again from scratch. It is flat and dark, with one accent colour and no
glows. A live core on the overview shows each part of the protection as an arc. Motion is kept
small and runs only while the window is visible (it is off over Remote Desktop and on weak
graphics). Resizing or maximising the window no longer moves headings and text: pages hold their
left edge, and wide screens get a reading width instead of stretched lines. Every dialog follows.
Nothing moved: the same sections, buttons and keyboard paths.

### Windows, without the extras
A new page, **Windows**, in the spirit of the old Win 10 Tweaker, rebuilt for Windows 11 24H2
and later. 97 settings in 11 groups: telemetry and tracking, ads and nags, Copilot and Recall,
Start search, Explorer, Edge, OneDrive, services, built-in apps, games and input, and old
"extra doors" (AutoRun, LLMNR, Remote Registry, firmware programs). Each row:
- reads its state from Windows itself, not from a list of what we did;
- says what changes and what you lose, with a risk mark;
- turns back with one click to exactly the value it had before (kept in `state\tweaks.json`).

**Recommended** applies the safe set at once after creating a restore point; **Put everything
back** undoes all of it.

Things people ask for most:
- **OneDrive:** bring Desktop, Documents and the rest back from OneDrive (copied first, never
  moved), then uninstall it. It refuses to uninstall while any folder still points into OneDrive.
- **Explorer menu:** **Take ownership** of a file or a folder with everything in it. It refuses
  drive roots, Windows, Program Files, WindowsApps and profile roots, where an owner change breaks
  the system. **Check file** shows who signed it and opens its SHA-256 on VirusTotal (only the
  fingerprint leaves the PC). **Restart Explorer** sits on the desktop menu.
- **USB history:** forget the records of every stick and drive that is not plugged in now.

Deliberately not included: turning off Defender, SmartScreen, UAC, the firewall or Windows
Update, clearing event logs, removing Microsoft Store or Get Help. Those make a PC less safe or
break repair, and the tools that do them are where most "my Windows broke" threads begin.

## 3.5.2 — 2026-12-01

- **The list task repairs broken rules by itself.** Ad rules built by a version before 3.5.1
  carry empty values that Chrome rejects, and the task used to wait three days before rebuilding
  ad lists. Now it checks the rule files on every run (at sign-in and every 6 hours): if one has an
  empty value, the lists are rebuilt right away. Checked on this machine: the task rebuilt the
  lists, the extension reloaded itself, and Chrome's index went from 1.8 MB to 4.9 MB with the
  54 domain bundles back in it.

## 3.5.1 — 2026-12-01

### Ad lists Chrome rejected
After 3.5.0's automatic list update, Chrome's extension page showed "lists.json: Rule with id 1
couldn't be parsed… 'RequestMethod': expected "connect" or … got """. The plain ad domains
from the lists are packed into bundles of thousands of domains per rule (54 rules on this
machine). Every bundle went out with `"requestMethods":[""]` and `"excludedRequestDomains":[""]`,
and Chrome dropped each one whole: most domain-based ad blocking was off. Cause: those fields
don't exist on bundles, and in PowerShell `@($null).Count` is 1, not 0. The bug dates back to 3.1
(`$method` and `$denyallow` support); it only showed now because the lists hadn't been rebuilt
since 16.10. Empty values are now dropped where the rule is written. A test compiles typical
lines (domain bundles, `$method`, `$denyallow`, types, exceptions) and checks that no rule has an
empty value or a method Chrome refuses. Rebuilt and loaded into Chrome 158: all 54 bundles load
and block.

### A copied profile in Temp was a note, not an alarm
The full scan treated any `Network\Cookies` under `AppData\Local\...` as a program's own cookie
store. The standard Temp folder is `AppData\Local\Temp`, so "Temp" counted as a program, and a
browser profile copied there (exactly where stealers put it) came out as "own cookie store of
program: Temp". On a machine where TEMP lives on another drive this never showed. The guard's
minute sweep skipped every `Network\Cookies` file outright. Now neither Temp nor a file with a
copy trace (written earlier than created) counts as a program's store, in the scan or the
guard.

## 3.5.0 — 2026-11-29

### Dangerous sites are stopped in the browser
On 29.11.2026 Chrome opened `loadtpastell.org`, a malicious pop-up network ("JS/Adware.Atocari"),
and ESET cut the connection. CookieGuard's own blocker should have stopped it first: the domain
is in EasyList, which the blocker turns on by default. But its lists were last downloaded on
16.10, and nothing ever refreshed them. They also only covered ads.

- **A dangerous-sites rule set in the blocker extension**, built from four lists that track
  dangerous addresses specifically: HaGeZi Pop-Up Ads (malicious pop-ups and redirects, this
  case), HaGeZi Threat Intelligence mini (malware, phishing, scams, command servers), URLhaus
  (live malware hosts) and the Phishing Filter. That's about 235,000 domains, subdomains
  included, in 14 browser rules: the browser matches a whole list per rule, so there's no
  slowdown. The browser checks addresses itself; the extension still has no network access and
  sees nothing but its own rules firing.
- **Dangerous rules outrank ad exceptions**, so an `@@` rule in an ad list can't open a dangerous
  site. Your own "allow this site" still wins.
- **A warning page instead of a bare error.** It shows the address struck through, which list
  flagged it, what that kind of site does (pop-up networks beg for notifications and fake browser
  updates; phishing pretends to be your bank), and how people usually end up there. "Get me out of
  here" opens a new tab instead of going back to the page that redirected you. Behind "I
  understand the risk": open once (a session rule that expires in an hour) or always allow.
- **The lists update by themselves.** A new task, "CookieGuard Lists", runs as you, at sign-in
  and every 6 hours: dangerous sites every run, ad lists every 3 days. The window sets it up
  whenever the blocker is installed and the task is missing, and runs it right away. It needs no
  administrator rights and writes only to the extension folder in your profile. CookieGuard
  recognises the task as its own, so it never shows up as a suspicious autostart entry.
- **Never-block safeguards.** A rule covers all subdomains, so a list entry such as `github.io`
  would take down every GitHub Pages site. Big platforms are skipped (Google, Microsoft, GitHub,
  Cloudflare, Telegram, Yandex, VK, Anthropic and others). A single subdomain of them can still be
  listed.
- The extension popup shows how many dangerous sites were stopped today and in total, and how
  fresh the lists are.

### Scan: which sites can send you notifications
Malicious ad networks live on "Allow notifications": the permission outlasts the tab, and the site
keeps sending "virus detected" and scam links for months. The scan now lists every site that may
send notifications in Chrome, Edge and Brave, with the date it was allowed. A site on the
dangerous lists is a warning; others are notes with steps to revoke them. Browser settings
files with duplicate keys, which `ConvertFrom-Json` refuses, are read section by section.

### Fixed
- "Always allow" and the popup's "turn off here" could fail silently. Saving the setting
  started two rule rebuilds at once, both added rule 1000, and the second one failed. Rebuilds now
  run one at a time.

## 3.4.2 — 2026-11-29

### The guard reads only new events
3.4.1's load report named the slow part right away. In three minutes running, reading the
Security log took 17–19 s per pass, while every other part stayed around a second.

- The guard asked for "records with a number above N, oldest first". The event log service can't
  jump to N: it reads the log from the very beginning. Here that meant the whole 256 MB Security
  log on every pass, about 1 s normally and 17–19 s when the file wasn't in memory.
- Now it keeps a bookmark at the last event it handled and reads straight on from there, so a
  pass costs as much as the number of new events. On the 9 MB System log that's 9 ms instead of
  38 ms, and the old way grows with log size. If the bookmark has rotated out of the log, the
  guard falls back to the old query once.
- The copy sweep (once a minute over Temp, Downloads, Documents, Desktop, ProgramData) compares
  names before creating any file objects: 0.9 s instead of 2.1 s with the same 271 finds, and it
  no longer follows folder links.

## 3.4.1 — 2026-11-29

### CookieGuard no longer alarms about itself
Right after updating to 3.4.0, the guard raised 15 warnings: "an outside program touched the
cookie file: powershell.exe (permission change)". That powershell.exe was CookieGuard itself. The
one-time cleanup removed the old folder rule, and the guard set the new rule on `User Data`. In
both cases Windows rewrites the permissions of every file inside the folder, including databases
that already carry an audit rule. Access events only skipped CookieGuard's own process for the decoy
file, never for real databases.

- A permission change by CookieGuard itself is no longer shown. That covers the guard, its cleanup,
  the window and the audit installer, recognised by their command line from the program folder
  (only an administrator can write there), by the guard's own process ID, or by a launch already seen
  in the process log. A process that has already exited is still recognised.
- **Reading a database's contents still raises an alarm**, even for CookieGuard's own processes.
  A stranger changing permissions is reported as before.

### The guard's report names the slow part
On this machine the guard sees about 300–530 process launches and 230–410 file-access events a
minute. It keeps up (0 s behind after the first minutes), but some passes still take 19–24 s.
The load report now gives the longest time of each part of a pass: log events, new processes,
hosts, network, each agent (debug port, injection, shadow copies, key), the copy sweep, the
minute protection check and notifications. The next fix can go to the part that is actually
slow instead of a guess.

### Proven in CI
`tests\KeyAudit.Tests.ps1` now saves `Local State` the way Chrome does (`ReplaceFile`, ignoring
metadata it cannot carry over), and an exception fails the test instead of being swallowed.

## 3.4.0 — 2026-11-29

### "Cookie and password databases" stays on
The tile kept dropping to "Off" minutes after "Fix", and had never been stable. The guard's own
report said 21 of 21 the whole time. Two causes, both fixed at the root.

- **The key no longer loses its audit rule.** Chrome, Edge and Brave save `Local State` (the key
  that decrypts cookies) by writing a temporary file and swapping it in with `ReplaceFile`, which
  carries over permissions but not audit rules. On this machine that happened every ~18 seconds;
  the guard put the rule back on its next tick, and between the save and the tick the key could
  be read without a trace. The rule now also sits on the `User Data` folder, for the files directly
  in it only: the swapped-in file is born audited. Profile folders are untouched, so their
  thousands of files do not flood the security log. Firefox's `logins.json` is saved the same way,
  and its profile folder gets the same rule. CI now runs a Chrome-style save with and without
  the folder rule (`tests\KeyAudit.Tests.ps1`).
- **The window no longer calls the guard's work "off".** A window with administrator rights
  read the rules itself and caught the moment between "the browser re-saved a file" and the
  guard's tick. A file the browser wrote in the last two minutes, or one that was never audited
  yet, now reads "the browser just re-saved it, the guard is putting the rule back", and the window
  asks the guard to do it now. A rule missing from a file nobody touched is still "Off".
- "Fix" no longer logs "Could not enable" once an hour when the browser re-saves a file in the
  middle of the fix.

### The guard stops freezing
The watchdog restarted the guard up to seven times an hour ("agents are silent", "heartbeat
lost"). Every new process cost the guard up to seven separate WMI queries, about 190 ms. A burst
of processes (headless Chrome for screenshots, Claude sessions, builds: dozens in a few seconds)
stopped its loop for tens of seconds. The heartbeat, the agent roll-call and the 1.5-second key
watch all stalled with it.

- One process-table snapshot per pass (56 ms for 414 processes); ancestors come from the same
  snapshot. 60 lookups take well under a second instead of 11.
- A pass is capped at a few seconds. Whatever is left over (log events, new processes) is picked up
  on the next pass from where it stopped; nothing is skipped.
- The guard reports its load once a minute: passes, average and longest pass, log events and new
  processes per minute, how far behind the log it is. The "Guard alive" tile says when it is
  falling behind.
- Before 3.4, `Install-Audit` put an inherited "write and delete" rule on every profile folder,
  and it spread to the cache, history and LevelDB files. Every file the browser created or
  deleted wrote a security-log event that the guard had to page through. The guard now removes that
  rule once, in a separate process (`scripts\Clean-DirAudit.ps1`), and the installer no longer sets it.

### False alarms
- **CookieGuard's own watchdog as "suspicious PowerShell".** Since 3.1 the scripts live in
  `scripts\`, but the check that recognises our own scheduled tasks still looked in the program
  root.
- **"The process hides its image"** for any SYSTEM process seen from a window without
  administrator rights. Windows does not give such a window those paths. The path now comes from
  the command line, and "hides" is only said where it could have been seen.
- **"Browser is listening on port N"** for a headless Chrome that had already exited by the time
  its command line was read. A browser that is gone gives nothing away; its launch is judged from
  the process log, together with its profile.

## 3.3.1 — 2026-11-29

### Trust for autostart entries
- **"Trust" on an autostart entry trusts the entry, not powershell.exe.** A scheduled task such
  as `\Temp Sweep` is `powershell.exe -WindowStyle Hidden -File script.ps1`, and it was CRITICAL
  on every scan with no way to say "I know this one". "Trust" offered the file from the entry,
  that is powershell.exe itself, which would have silenced every PowerShell task and every
  PowerShell launch in the monitor.
- The trust is tied to where the entry lives (task, Run value, startup folder, service), its
  exact command and a fingerprint of every file the command names: a signed program by signature
  and path (a Windows update does not break it), a script or unsigned program by SHA256.
- If the script, the command or the program changes, the entry is a finding again, and its
  details say what changed: "you trusted this entry, but since then the file sweep-temp.ps1
  changed".
- A trusted entry shows as OK in "Autostart" and leaves "Findings". Earlier file trust in
  `powershell.exe` and other interpreters no longer covers autostart entries.

### Trust that is saved, or says it was not
- Without administrator rights the data folder is read-only, and "Trust" or "Remove trust"
  reported success while saving nothing: the trust vanished on the next reread. Now the window
  says the list was not saved and why.

## 3.3.0 — 2026-11-28

### The window sees what the guard sees
The window usually runs without administrator rights, and then Windows hides most of the
protection from it: the audit rules on the cookie and password databases (every one of the 21
files answered `PrivilegeNotHeldException`), the audit policy, the security log and the tasks
created as SYSTEM. The "Cookie and password databases" tile stayed a question mark forever, the
guard and watchdog tasks read as "missing", the title bar said "audit: off" in red, and "Fix"
asked for elevation to switch on what was already on.

- **The guard reports.** Once a minute, and whenever the window asks, the guard (running as
  SYSTEM) writes `state\protect-status.json`: every protection part, every database file one by
  one, and what it turned back on. The window takes that answer wherever its own is missing and
  labels each tile **GUARD** or **WINDOW**. An answer older than 2.5 minutes is not used.
- **"Fix" without UAC.** Without rights the button first asks the guard through the named event
  `Global\CookieGuard.HealNow`. Any signed-in user may raise it; it carries no commands or
  parameters, and the guard serves it at most every 8 seconds. Both sides check that the event
  belongs to SYSTEM or Administrators: a program that grabs the name first is refused and
  reported. Only if the guard cannot help is the elevated path offered. **Check now** asks the same without fixing.
- **No more false "off".** A task that cannot be seen without rights is "unknown", not "missing".
  The overview tile, the title chip, the audit toggle, the monitor message, the scan's audit
  finding and the "Why is it not working" check all use the guard's answer instead of reading
  "access denied" as "disabled".
- **Access history without rights** comes from the guard's own chronicle.
- **The encryption key without gaps.** Chrome saves `Local State` by replacing the file, which
  drops its audit rule. The guard now checks its write time on every 1.5-second tick and puts
  the rule back at once instead of within a minute.
- One pass over the databases per guard round instead of three.

### Far fewer false alarms in the system scan
- **Browser-made profiles are not copies.** Hundreds of profiles that Chrome creates itself in
  `Temp` for renders, tests and Playwright turned every scan into "793 critical findings". The
  scan now uses the same timestamp test as the guard (3.2): they become one note; a copied
  profile is still CRITICAL, one row per profile; a loose database file without a profile is
  still CRITICAL.
- **Autostart:** a bare `powershell.exe` in a task is resolved in System32 instead of being
  "not found on disk".

### Interface
- **Overview starts with protection.** A shield in the state colour, breathing while the guard
  is alive; one square per protection part; then the three scan numbers, the latest alerts and
  the instruments. The main button is "Scan system" until the first scan.
- **Protection page:** state, whose answer it is and how old; tiles with a state mark and a
  source tag; every database file in a table; what the guard turned back on; how many times the
  encryption key was put back under audit.
- **Sections regrouped:** Overview, Protection, Monitor on top; "System review" (findings, file
  check, processes, extensions, autostart, launches, network, AppData); "Storage" (quarantine,
  trusted, log). **Settings** moved off the Protection page to its own page, pinned to the
  bottom of the column, with an "About" block (window and guard versions, folders, rights).
- **Live states:** a pulse line under the title bar while the guard is alive, the guard's dot in
  the status bar, badges on sections, a result toast, staggered tiles, a 24-hour histogram on
  the monitor, an empty state on Findings, a busy overlay on pages waiting for a long job.
- Title-bar chips are buttons: protection state → Protection, monitor → Monitor.

### Small things
- **Language, scale and "monitor on" are remembered without rights** — per person in
  `%APPDATA%\CookieGuard\window.json`, falling back to the old shared settings.
- **Auto-quarantine** could not be saved without rights and the toggle silently lied. Now it
  explains and saves through `scripts\Set-Option.ps1` (UAC, whitelisted names only).
- The window reads the tail of the event chronicle instead of 13 MB on every start.
- **Update refuses a git working copy.** "Update" in a folder with `.git` would overwrite the
  working tree with `main` and delete new modules; it now says to use git instead.
- "Inspect" no longer floods the console with `Test-Path` errors on registry values with quotes.
- Version in the window; `tests\` (rules, protection truth, dictionary, replay) is not copied
  into installations.

### Upgrade
Nothing to migrate: state files, logs and `audited-files.txt` keep their format. A 3.2 window
next to a 3.3 guard simply ignores the new report; a 3.3 window next to a 3.2 guard falls back to
its own checks and the elevated "Fix" until the guard restarts on the new code (it does so by
itself within a minute of the update).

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
