<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/hero.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/hero.en.light.svg">
  <img src="docs/assets/readme/hero.en.light.svg" width="100%" alt="CookieGuard: security suite for Windows that protects what infostealers actually steal, your browser sessions and passwords">
</picture>

<div align="center">

<a href="https://github.com/SpawRon/CookieGuard/releases/latest"><img src="docs/assets/readme/download.en.svg" height="56" alt="Download CookieGuard for Windows"></a>

[![Release](https://img.shields.io/github/v/release/SpawRon/CookieGuard?style=flat-square&label=release&labelColor=151A2E&color=6D5BF0)](https://github.com/SpawRon/CookieGuard/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/SpawRon/CookieGuard/total?style=flat-square&labelColor=151A2E&color=0C9466)](https://github.com/SpawRon/CookieGuard/releases)
[![Platform](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D4?style=flat-square&logo=windows&logoColor=white&labelColor=151A2E)](#install)
[![License](https://img.shields.io/github/license/SpawRon/CookieGuard?style=flat-square&labelColor=151A2E&color=6D7493)](LICENSE)
[![Last commit](https://img.shields.io/github/last-commit/SpawRon/CookieGuard?style=flat-square&labelColor=151A2E&color=6D7493)](https://github.com/SpawRon/CookieGuard/commits/main)

[Features](#what-it-does) · [Inside](#inside-the-app) · [Compared to classic AV](#cookieguard-vs-a-classic-antivirus) · [Install](#install) · [How it works](#how-it-works) · [Privacy](#privacy) · [FAQ](#faq) · [**Русский**](README.ru.md)

</div>

Modern account theft doesn't need a virus your antivirus knows. A stealer reads the
browser's cookie database, or starts Chrome with a debug port and asks it for decrypted
cookies, then posts the archive to a Telegram bot. It's done in seconds, and nothing
"malicious" ever touches the disk.

CookieGuard covers the jobs you expect from an antivirus: scanning files, a real-time
guard, quarantine and web filtering. On top of that it watches every way into your cookies
and passwords. It doesn't just answer "is this file known to be bad?". It answers
**who touched your cookies, how, when, and where the data went next**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/stats.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/stats.en.light.svg">
  <img src="docs/assets/readme/stats.en.light.svg" width="100%" alt="8 watch agents, 10 checkpoints for every connection, about 70 antivirus engines via VirusTotal, about 200 persistence points in the baseline, 97 reversible Windows settings, 0 third-party binaries">
</picture>

## Anatomy of a cookie theft

A stealer has only a few ways to get at your sessions, and each of them leaves a trace that
someone can watch. CookieGuard watches all of them at once:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/theft.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/theft.en.light.svg">
  <img src="docs/assets/readme/theft.en.light.svg" width="100%" alt="Six steps of a cookie theft and the CookieGuard part that catches each: decoy profile, kernel file audit, encryption-key agent, debug-port agent, shadow-copy agent, network checkpoints">
</picture>

## What it does

<table>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/guard.svg" width="40" alt=""></td><td><b>Real-time guard</b><br>Runs as SYSTEM from boot, without a window, even before anyone signs in. A separate watchdog restarts it within a minute if it gets killed.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/cookie.svg" width="40" alt=""></td><td><b>Cookie & password audit</b><br>The Windows kernel logs every process that opens <code>Cookies</code>, <code>Login Data</code>, <code>Local State</code> or <code>key4.db</code>, for every profile of every browser. You see the program, PID, command line and exact time.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/agents.svg" width="40" alt=""></td><td><b>8 watch agents</b><br>File audit, decoy profiles, debug-port detection, encryption-key access, shadow-copy tricks, DLL injection into browsers, exfil network, <code>hosts</code>. Each one checks in, and silence counts as an alarm.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/decoy.svg" width="40" alt=""></td><td><b>Decoy profiles</b><br>A fake <code>Profile 99</code> in every browser. Browsers never open it; a stealer looping over profiles does, and gets caught red-handed.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/network.svg" width="40" alt=""></td><td><b>Network checkpoints</b><br>10 checks per connection: signature, publisher, folder, DNS name, <code>hosts</code> spoofing, exfil channels (Telegram API, Discord webhooks, file drops), proxy, file age, VirusTotal, trust.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/autovt.svg" width="40" alt=""></td><td><b>Alerts check the right file</b> <sup>NEW</sup><br>When the guard raises an alert and a VirusTotal key is set, it works out which file actually matters: the script a system process ran, the DLL <code>rundll32</code> loaded, the program that started it, the domain it talks to. Not <code>powershell.exe</code> itself. That file is checked on VirusTotal right away, and a program or script VirusTotal has never seen is uploaded for analysis. Both are switches in <b>Settings</b>.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/file.svg" width="40" alt=""></td><td><b>File & archive check</b><br>Drop a file, folder or archive on the window. It unpacks archives, including nested and password-protected ones, then checks them against <b>~70 engines</b> via VirusTotal. A manual check sends only the SHA-256 hash, never the file.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/baseline.svg" width="40" alt=""></td><td><b>System baseline</b><br>Snapshots ~200 persistence points (autoruns, extensions, certificates, proxy, services, AV exclusions) and shows exactly what changed since your system was clean.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/undo.svg" width="40" alt=""></td><td><b>Fix all, with undo</b><br>One checklist for every fixable finding. Every change is reversible from <code>undo\</code>.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/quarantine.svg" width="40" alt=""></td><td><b>Quarantine & kill</b><br>Byte-for-byte reversible quarantine, process termination and neutralization, with an optional auto-quarantine for files with 5+ detections.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/adblock.svg" width="40" alt=""></td><td><b>Own ad blocker</b><br>Extension for Chrome, Edge and Brave. Choose EasyList, EasyPrivacy, AdGuard, Fanboy, or add your own list URL. Missed an ad? Right-click it → <b>Hide this element</b>. It updates itself and never touches the network.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/dns.svg" width="40" alt=""></td><td><b>Safe DNS</b><br>One click switches to a filtering DNS (malware, phishing, ads) and back.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/windows.svg" width="40" alt=""></td><td><b>Windows, without the extras</b><br>97 settings in 11 groups in the spirit of Win 10 Tweaker, rebuilt for Windows 11: telemetry, ads in Start and Settings, Copilot, Recall, Bing in search, Edge nagging, OneDrive taking over your Desktop, built-in apps, Game DVR. Plus Explorer items: <b>Take ownership</b> of a folder and everything in it, <b>Check file</b> (signer + VirusTotal by hash), <b>Restart Explorer</b>. Every switch saves the old value first and puts it back exactly. It never turns off Defender, SmartScreen, UAC, the firewall or security updates.</td></tr>
<tr><td width="64" align="center" valign="top"><img src="docs/assets/readme/icons/heal.svg" width="40" alt=""></td><td><b>Self-healing</b><br>Every protection part is checked once a minute and switched back on if anything turned it off, and that change itself becomes an alert.</td></tr>
</table>

## Inside the app

<img src="docs/assets/readme/screens/overview.en.png" width="100%" alt="CookieGuard overview: the live core shows every part of the protection as an arc, with findings, recent alerts and status">

<table>
<tr>
<td width="33%" valign="top"><a href="docs/assets/readme/screens/protection.en.png"><img src="docs/assets/readme/screens/protection.en.png" alt="Protection page"></a><br><sub><b>Protection.</b> Every part of auto-protection, and whose answer it is: the window's or the guard's.</sub></td>
<td width="33%" valign="top"><a href="docs/assets/readme/screens/findings.en.png"><img src="docs/assets/readme/screens/findings.en.png" alt="Findings with the analysis panel"></a><br><sub><b>Findings.</b> Click a row: the analysis opens on the right with everything you can do about it.</sub></td>
<td width="33%" valign="top"><a href="docs/assets/readme/screens/windows.en.png"><img src="docs/assets/readme/screens/windows.en.png" alt="Windows page"></a><br><sub><b>Windows.</b> Each row reads its state from Windows itself and says what you lose.</sub></td>
</tr>
</table>

## Eight watch agents

The file audit sees who **opened** the cookie database. But the database can be stolen without
opening it: take a shadow copy of the disk, ask the browser for cookies through its debug port,
read the browser's memory with a foreign library. So the database is surrounded by independent
agents, each looking from its own side, each on its own schedule:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/agents.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/agents.en.light.svg">
  <img src="docs/assets/readme/agents.en.light.svg" width="100%" alt="Eight watch agents around the cookie database: file audit, decoy profiles, debug port, encryption key, shadow copies, injection, exfil network, hosts. The watchdog restarts the guard if an agent goes silent.">
</picture>

Short-lived tools (`esentutl` runs for a fraction of a second) are seen through the process
launch log, event 4688, not by polling the process list. Turning auto-protection off removes the
decoys.

## Ten checkpoints per connection

A program that touched your cookies, or one that looks like malware, stays under network watch
for **10 minutes**. Every new connection it opens becomes a **SHADOW PATH** event with the
address, the DNS name and the evidence, and goes through ten checkpoints. The verdict is their
sum: *normal*, *check* or *danger*.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/checkpoints.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/checkpoints.en.light.svg">
  <img src="docs/assets/readme/checkpoints.en.light.svg" width="100%" alt="Ten checkpoints on a connection from svchost32.exe to api.telegram.org: signature, publisher, folder, DNS name, hosts, exfil channel, proxy, file age, VirusTotal, trust. 3 of 10 passed, verdict danger.">
</picture>

Any outside program that talks to the Telegram API, Discord webhooks or file drops (gofile,
transfer.sh, catbox, pastebin, ngrok…) is an event of its own. Telegram, Discord, browsers and
programs from known publishers are left alone, and your own bot or proxy can be marked as trusted.

<details>
<summary><b>Where the network watch ends</b></summary>

It polls connections every three seconds; it doesn't intercept them. A connection shorter than
three seconds can slip between two polls, the amount of data sent isn't visible, and behind a
local proxy (Karing, v2ray) the final address isn't visible either. What you do see is "sends
through proxy such-and-such" and who that proxy is.
</details>

## Alerts that check the right file

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/autocheck.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/autocheck.en.light.svg">
  <img src="docs/assets/readme/autocheck.en.light.svg" width="100%" alt="When an alert is raised and a VirusTotal key is set, CookieGuard checks the file that matters: the script wscript ran, the DLL rundll32 loaded, the program that started powershell, the domain a connection talks to. Known files are checked by hash; unknown suspicious ones are uploaded for analysis, which can be turned off.">
</picture>

An alert about `powershell.exe` or `rundll32.exe` used to point at a signed Windows file, and
checking that file on VirusTotal tells you nothing. Now CookieGuard follows the alert to the file
behind it and checks *that* file right away, so the alert arrives with a verdict instead of a
homework task. If VirusTotal calls it malicious, a second alert names the whole chain: what started
it and what it ran. A "clean" answer never cancels a red alert.

* It needs your own free VirusTotal key. Requests run one at a time in a separate background
  process, within the free key's limits (4 a minute, 480 a day), so the guard never waits on the
  network.
* Only programs and scripts up to 32 MB are ever uploaded, and only from alerts. Browser data,
  documents, databases, archives and scripts that seem to hold a key or a password are never sent.
* Uploaded files are visible to VirusTotal's members, so both **Automatic alert checks** and
  **Upload unknown files** are switches in **Settings**.

## CookieGuard vs a classic antivirus

| | Classic antivirus | **CookieGuard** |
|---|:---:|:---:|
| Check files against known malware | own engine | ✅ ~70 engines via VirusTotal, by hash |
| Real-time background guard | ✅ | ✅ SYSTEM service + watchdog |
| Quarantine | ✅ | ✅ reversible, byte for byte |
| Web filtering / ad blocking | paid add-on | ✅ built in, your choice of lists |
| **Shows which program opened your cookie database** | — | ✅ kernel audit, with command line |
| **Catches debug-port cookie theft (Chrome 127+ bypass)** | rarely | ✅ |
| **Decoy browser profiles** | — | ✅ |
| **Sees cookies leaving via Telegram, Discord or file drops** | — | ✅ |
| **Checks the file behind an alert, not the Windows tool it used** | — | ✅ automatic, with your VirusTotal key |
| **Explains every root certificate and whether it can read HTTPS** | — | ✅ |
| **Checks browser extensions against the store** | — | ✅ |
| **Diffs your whole system against a known-good baseline** | — | ✅ |
| **Line-by-line `hosts` changes, with who made them** | partial | ✅ |
| Uploads your files to a cloud | often | only unknown programs and scripts from alerts, to VirusTotal, and you can turn it off |
| Rules you can read | closed signatures | ✅ plain-text rules in `lib\` |
| Price | subscription | **free, MIT** |

**Rules, not signatures.** A signature only catches malware someone has already seen. CookieGuard's
rules describe *behaviour*: "a program that isn't a browser opened the cookie database", "a browser
was started with a remote debugging port", "an unsigned process just connected to the Telegram API".
Brand-new malware has to do one of these things to steal anything, so it gets caught too.

It works alongside the antivirus you already have (Defender, ESET, Kaspersky and others) and
never fights it.

## Windows, without the extras

The **Windows** page is what Win 10 Tweaker used to do, rebuilt for Windows 11 24H2 and later,
without the parts that make a PC less safe.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/windows.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/windows.en.light.svg">
  <img src="docs/assets/readme/windows.en.light.svg" width="100%" alt="97 Windows settings in 11 groups, coloured by risk: safe, has a catch, careful. Recommended applies the safe set at once; Put everything back restores every value. Never turned off: Defender, SmartScreen, UAC, firewall, security updates.">
</picture>

* Each row reads its state from Windows itself, not from a list of what was changed, and says
  what changes, what you lose, and how risky it is.
* **Recommended** applies the safe set at once after creating a restore point; **Put everything
  back** undoes all of it. Old values are kept in `state\tweaks.json`.
* **OneDrive:** bring Desktop, Documents and the rest back from OneDrive (copied first, never
  moved), then uninstall it.
* **Explorer menu:** **Take ownership** (refuses drive roots, Windows, Program Files and profile
  roots), **Check file** (signer + SHA-256 on VirusTotal), **Restart Explorer**.

## Install

1. Download `CookieGuard-x.y.z.zip` from the **[latest release](https://github.com/SpawRon/CookieGuard/releases/latest)** and unpack it. The `.sha256` file next to it lets you check the download. (**Code → Download ZIP** works too.)
2. Run **`Setup.cmd`** and accept the administrator prompt.
3. Start CookieGuard from the Start menu, go to **Protection** and turn on **Auto-protection**.

That's all. The installer puts the app into `C:\Program Files\CookieGuard`, where an unprivileged
process can't tamper with it, and keeps its data in an admin-only `C:\ProgramData\CookieGuard`.

**Requirements:** Windows 10 or 11, built-in PowerShell 5.1 and .NET Framework 4.x. Nothing else
to install, and no third-party binaries.

**Portable mode:** unpack anywhere and run `CookieGuard.exe`. All data stays next to the app.

**Update:** **Settings → Program version → Update**. It installs the latest release from this
repository over HTTPS, never runs anything from the download, and never touches your data. The
ad-blocker extension updates itself after the app does.

**Uninstall:** *Settings → Apps → CookieGuard*, or `scripts\Uninstall.ps1`. Evidence and logs are
kept unless you add `-RemoveData`.

## How it works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/arch.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/arch.en.light.svg">
  <img src="docs/assets/readme/arch.en.light.svg" width="100%" alt="Sources (Windows Security log, browser data, connections) feed eight watch agents; the agents feed the guard, a SYSTEM service; the guard writes the event journal, watches the network, updates the window and checks files on VirusTotal; a separate watchdog restarts the guard.">
</picture>

* The guard reads the Windows Security log (events 4656/4663 for file access and 4688 for process
  launches). These records come from the kernel, so a normal program can't forge or hide them.
* A program that touched cookies stays under network watch for 10 minutes. Every new connection is
  logged with its address, DNS name and owner.
* Every agent checks in to `state\agents.json`. The watchdog, a separate process, compares the
  check-ins and restarts the guard if an agent goes silent.
* Alerts are written to `logs\events-YYYY-MM.jsonl`, so they survive restarts, reboots and
  updates.

The full manual, with every part, what it sees and where its limits are, is in
[`docs/GUIDE.ru.md`](docs/GUIDE.ru.md) (Russian).

## Privacy

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/privacy.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/privacy.en.light.svg">
  <img src="docs/assets/readme/privacy.en.light.svg" width="100%" alt="What leaves your PC: cookie and password contents never; a file hash goes to VirusTotal on a button or on an alert when a key is set; an unknown suspicious file from an alert goes to VirusTotal itself and this can be turned off; an extension ID goes to the store check; evidence for Ask an AI only goes to your clipboard; the ad blocker has no network access.">
</picture>

CookieGuard **never reads the contents** of your cookies or passwords. It only records who
touches them. Nothing leaves your PC unless you press a button for it or set a VirusTotal key:

* **VirusTotal, on a button** (file check, Explorer's *Check file*, a finding): only the SHA-256 hash.
* **VirusTotal, on an alert** (only when you have set a key): the file that matters is checked by
  its hash. If VirusTotal has never seen it and it is a program or script from the alert, **the
  file itself is sent to VirusTotal** for analysis, and VirusTotal's members can see it. For known
  files only the hash is sent. Browser data, documents, databases, archives, files inside your own
  git projects and scripts that seem to hold a key or a password are never sent; the script that
  launched the suspect (often your own code) is sent only on a red alert. Addresses from the command
  line are asked about without their `?parameters`, and an address whose path looks like a token
  (webhooks, bot links) is reduced to its domain. **Settings → Upload unknown files** turns the upload off;
  **Automatic alert checks** turns the whole thing off.
* **Extension store check**: only the extension ID.
* **Ask an AI**: prepares a text with the evidence and puts it on your clipboard. You decide where to paste it.

The ad blocker has no `webRequest`, `cookies` or `history` permission, and its CSP forbids any
network access. The browser itself applies the block rules. `contextMenus` adds the right-click
item; `scripting` only loads the extension's own picker into a tab that was open before an update.

## FAQ

<details>
<summary><b>Will it conflict with my antivirus?</b></summary>

No. It detects ESET, Kaspersky, Defender and others, and doesn't raise "protection off" alarms when
another AV is the active one. It never disables or replaces anything.
</details>

<details>
<summary><b>What exactly does the automatic VirusTotal check send?</b></summary>

Nothing at all until you set your own VirusTotal key. With a key, an alert sends the SHA-256 hash of
the file that matters. Only if VirusTotal has never seen that file and it is a program or script (up
to 32 MB) does the file itself go to VirusTotal for analysis, and you can turn that off in
**Settings**. Cookie and password contents are never read, so they can't be sent.
</details>

<details>
<summary><b>Why PowerShell and not a compiled app?</b></summary>

Every rule and check is plain text that you can read in `lib\`. A security tool that asks for admin
rights should be auditable. The only native part is the 60 KB launcher, and its C# source is in
`build\Launcher.cs`. Helper types are compiled once on your own machine and cached in `cache\`.
</details>

<details>
<summary><b>Why is the ad blocker installed via "Load unpacked"?</b></summary>

Chrome, Edge and Brave don't let any program install an unpacked extension silently. That rule is
browser protection, and CookieGuard won't bypass it. The app opens the extensions page and copies
the folder path for you, so it takes three clicks, once. After that, the extension updates
itself whenever the app does.
</details>

<details>
<summary><b>Some ads still get through. What can I do?</b></summary>

Open **Settings → Ad blocker → ⋯ → Choose filter lists** and add *AdGuard Base* or *AdGuard
Russian*, plus *Fanboy's Annoyance* for pop-ups and cookie banners. You can also add any list in
Adblock format by URL. For a single ad, right-click it and choose **Hide this element** (or press
**Hide an element** in the extension's popup): pick how wide the rule is, see how many blocks it
hides, and save. The popup lists what you hid on the site, and each rule can be taken back. Yandex
gets extra care: the rules cover every Yandex domain, and smart rules find ads by their «Реклама»
label, because Yandex reshuffles its class names with every release.
</details>

<details>
<summary><b>My cookies were already stolen. What now?</b></summary>

See [*If the theft already happened*](docs/GUIDE.ru.md#если-кража-уже-случилась). In short: sign out
of all sessions in every important account (that kills the stolen cookies), change passwords from a
clean device, then run **Scan system** and **Fix all**.
</details>

## Project layout

```
CookieGuard.ps1      main window            scripts\      guard service, watchdog, install / uninstall
CookieGuard.exe      launcher (C#)          lib\          checks, agents, monitor, network, trust
Setup.cmd            installer              lib\native\   C# helpers, compiled once and cached
ui\*.xaml            WPF windows and theme  lib\lang\     interface dictionaries (TSV)
adblock\             browser extension, MV3 build\        launcher source, icon generator
docs\                manual and images      .github\      CI, releases, issue templates
```

## License

[MIT](LICENSE). Use it, change it, share it. Found a bug or a stealer trick CookieGuard misses?
[Open an issue](https://github.com/SpawRon/CookieGuard/issues/new/choose).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/footer.en.dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/readme/footer.en.light.svg">
  <img src="docs/assets/readme/footer.en.light.svg" width="100%" alt="CookieGuard: free and open source, MIT. Every rule is plain text in lib.">
</picture>
