<div align="center">
  <img src="https://github.com/user-attachments/assets/cbd5c4e6-0262-4172-a19a-bf389f1557b4" width="128" alt="Medical app icon" />

  # Medical

  **Your medical history. In your hands.**

  A personal and family medical archive for macOS: original documents, records, and lab results over time, ready for a doctor or for your AI assistant.

  No account. No cloud. Your records stay on your Mac.

  [Download](https://github.com/Ta2-me2/Medical/releases/latest) · [Build from source](#building) · [Report an issue](https://github.com/Ta2-me2/Medical/issues)
</div>

---

## About

Years of medical paper end up in folders nobody reads: scans without names, lab forms in three languages, a vaccination card from childhood. Medical keeps the originals, writes a short record for each visit or test, and puts them on one timeline. When you see a doctor, in any country, it prints what they need.

The slow part is typing, so you do not have to do it. The Claude or ChatGPT app you already pay for reads the scans and writes drafts. You check each draft against its scan.

Everything lives in a folder you own: your files and readable JSON. The archive stays readable without the app.

> A personal archive, not a medical device. It does not diagnose, and neither should your assistant.

The interface is in English and Russian and follows your system language.

---

## Features

### Summary

Who this is, what is waiting for you, and what a doctor asks first: allergies, current problems, operations, medications, and what is due next.

<p align="center">
  <img src="docs/images/summary.png" width="92%" alt="Summary with drafts to check, allergies, and what is due" />
</p>

One library can hold a family. Switch people from the top of the sidebar; every section shows the person you chose.

### History

One timeline with a year rail: visits, tests, imaging, operations, vaccinations, prescriptions. If an old paper gives only a month or a year, the date stays that way.

<p align="center">
  <img src="docs/images/history.png" width="92%" alt="History with a year rail and record cards" />
</p>

### Lab Results

Every test as a chart over the years, each result beside the reference range of the laboratory that made it. Units are never converted. If two laboratories name a test differently, Medical suggests joining them, and you decide.

<p align="center">
  <img src="docs/images/lab-results.png" width="92%" alt="LDL cholesterol over five results, with the two latest outside the range" />
</p>

### Documents and Review

Import PDFs, photos, and scans. Originals are copied and never changed. Unread documents wait in **Documents**; drafts wait in **Review**, with the scan beside the fields. Lab tables can be edited like a spreadsheet, and you can paste a whole table.

<p align="center">
  <img src="docs/images/review.png" width="92%" alt="A laboratory report beside the values read from it" />
</p>

When a record says "repeat in six months", Medical keeps the order, shows it under **What's Due**, and links it to the result when it arrives.

### AI Assistants

Let the assistant you already pay for read your scans and fill in the records. Medical carries a local [MCP](https://modelcontextprotocol.io) server, so it needs no API key and has no AI of its own. Open **AI Assistants** in the sidebar:

- **Claude** (Mac app): press **Connect…** and choose Install in Claude. Start a new chat.
- **ChatGPT** (Mac app): press **Connect…**, confirm, then quit ChatGPT and open it again. It works for tasks that run on this Mac, not on chatgpt.com or a phone. Medical adds a section to `~/.codex/config.toml` and keeps a copy of the file as it was.
- **Claude Code**: press **Copy Command** and run it once in Terminal.
- **Any other app** that starts local (stdio) MCP servers: copy the path or the JSON from **Other Apps**.
- **In a browser or on a phone**: use **File for AI Chat** below.

Then ask, for example, *"Read the new documents in Medical and write drafts."*

An assistant can read the whole library and write **drafts**, which wait in Review until you check them against the scan. It cannot delete anything, change a record you have checked, or change a profile. **Activity** on the same screen lists every change it made or was refused, with the time and the reason. Reading is not listed. What an assistant reads goes to the company that runs it, including any document numbers visible on a scan.

You can move Medical to another folder: open it once there and the connection works again. If you run Medical from its disk image, move it to Applications before connecting.

### Doctor Report

One PDF to print or send, modelled on the International Patient Summary: allergies, problems, medications, vaccinations, operations, results over time, and what is planned.

<p align="center">
  <img src="docs/images/doctor-report.png" width="92%" alt="Doctor Report with sections to include and a page preview" />
</p>

- Choose the doctor's language, with English beside it, the period, and the sections.
- Translations are suggested by your own assistant and printed only after you have checked them. They are not certified translations, and the report says so.
- Add the scanned pages your records cite: three relevant pages of a ninety-page document stay three pages.
- Drafts you have not checked are left out.

### File for AI Chat

Your history and lab results as one text file, with reading rules for the assistant, for a chat in a browser or on a phone. You see the whole text first. Passport, insurance, and other document numbers are hidden. Once sent, the file is with the company behind the chat.

### Adding from iPhone

Medical has no iPhone app: without a paid developer account one would stop working after seven days. Pages reach the Mac through things every iPhone already has. Open **File › Add from iPhone…** to set it up.

- **Incoming folder.** Choose *iCloud Drive › Medical Inbox* (or any folder). While Medical is open, and every time it opens, new PDFs and photos in that folder go to Documents as *Not Processed*. Medical keeps its own copy, checks it by SHA-256, skips files it already has, and then moves the file to the Trash, so iCloud only carries pages that have not arrived yet.
- **On iPhone, nothing to set up:** Files › iCloud Drive › Medical Inbox › ••• › **Scan Documents**.
- **Or a Home Screen shortcut**, made once in Shortcuts: add **Scan Documents** (or **Take Photo**), then **Save File** with *Ask Where to Save* off and *iCloud Drive › Medical Inbox* as the folder. Turn on *Show in Share Sheet* for Images and PDFs to send files from other apps too.
- **iPhone near the Mac:** **File › Import from iPhone or iPad › Scan Documents** or **Take Photo** (Continuity Camera).

### Libraries and Backup

**Library** in the menu bar keeps separate libraries side by side, saves the open one as a ZIP, restores it on another Mac, and checks every original against its SHA-256.

---

## Your Data

The library is a folder of readable JSON and original files:

```text
~/Library/Application Support/Medical/
└── Medical Library/
    ├── Archive.json    Medical records in readable JSON
    ├── Library.json    Library identity and format information
    ├── Originals/     Imported files, read-only and organized by year
    ├── Snapshots/     Previous versions of Archive.json
    ├── Assistant/     Changes from AI assistants and their log
    └── Removed/       Originals removed from the archive, kept on disk
```

- **Preserved originals.** Imported files are copied, hashed, and made read-only. The app adds records without modifying those files.
- **Atomic saves.** Each save replaces the archive atomically and keeps the previous version in `Snapshots/`.
- **Recoverable removals.** Removing a document moves its original to `Removed/` rather than destroying it.
- **Upgrading from 1.0.** The first time 2.0 opens a library, it converts the archive to the new format and keeps the old file in `Snapshots/` for good. Make a backup first, and do not open a converted library in 1.0 again: it does not know the new format and could save the archive without the new data.
- **Portable libraries.** Move, rename, copy, or back up the folder with Time Machine. Keep several libraries side by side.

## Privacy

Medical has no networking code: no accounts, cloud sync, analytics, crash reporting, or built-in AI. Your records leave this Mac only in three ways, each of them yours to choose:

- you export, print, share, or copy something;
- you connect an AI assistant: what it reads goes to the company that runs it, including numbers visible on a scan;
- you use an incoming folder in iCloud Drive: new pages pass through iCloud until Medical takes them.

The **John Appleseed** sample archive in the screenshots is fictional and is only ever added to an empty library.

---

## Installing

Requires **macOS 26** or later. One universal build, Apple Silicon and Intel.

1. Download the `.dmg` from [Releases](https://github.com/Ta2-me2/Medical/releases/latest) and drag **Medical** to **Applications**.
2. Open **Terminal** and run this once:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Medical.app
   ```

3. Open **Medical** from Applications.

Medical is signed ad hoc, without a paid Apple Developer certificate, so macOS blocks a copy downloaded from the internet: it says that the app *"is damaged"* or that Apple could not verify it. The command removes the quarantine mark from your installed copy. Run it only on a copy downloaded from this project's releases.

If you would rather not take that on faith — a reasonable position for an application that will hold your medical records — build it from source instead. The source here is all of it.

---

## Building

Requires **macOS 26** and **Xcode 27 with Swift 6**.

```bash
git clone https://github.com/Ta2-me2/Medical.git
cd Medical
open Medical.xcodeproj
```

Press **⌘R** in Xcode to build and run.

<details>
<summary><strong>Command-line build and tests</strong></summary>

Build a release version:

```bash
xcodebuild -project Medical.xcodeproj -scheme Medical -configuration Release build
```

Run the model checks:

```bash
./Tests/run.sh
```

The checks cover the model, storage and format upgrades, backup, the report, the file for AI chat, and the MCP server. They compile with `swiftc` and open no window.

</details>

For the storage format and design decisions, see [ARCHITECTURE.md](ARCHITECTURE.md), written in Russian.

---

<div align="center">
  Made with care by <a href="https://github.com/Ta2-me2">Ta2</a>

  MIT License — see <a href="LICENSE">LICENSE</a>.
</div>
