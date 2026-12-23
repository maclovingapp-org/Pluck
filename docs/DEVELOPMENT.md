# Working on Pluck

## Requirements

- A Mac with Apple silicon, macOS 26.0 or later (developed and tested on macOS 27.0)
- Xcode 26 or later to build (tested with Xcode 27.0)
- Rust, to compile the Harper grammar checker: `brew install rustup && rustup-init`, or https://rustup.rs. `build_and_run.sh` builds Harper automatically (`script/build_harper.sh`, about 3 minutes the first time).
- Swift packages (MLX, mlx-swift-lm, swift-transformers) and Rust crates are fetched by Xcode and Cargo on the first build, pinned by `Package.resolved` and `Vendor/HarperFFI/Cargo.lock`.

## Build and run

```bash
./script/build_and_run.sh --verify
```

The script stops any running Pluck, builds the Release configuration, stages the app at **`dist/Pluck.app`**, signs it, installs it as **`/Applications/Pluck.app`** (replacing the previous build; `--no-install` skips this), launches the installed copy through Launch Services (`open -n`) and, with `--verify`, confirms the process is running as `com.macloving.pluck`. It exits non-zero if any step fails.

| Option | Effect |
| --- | --- |
| `--verify` | Confirm the app launched and is registered with the right bundle identifier |
| `--logs` | Stream Pluck’s log afterwards (selection timings, permission changes; never text) |
| `--lab` | Also build **Selection Lab** into `dist/SelectionLab.app` |
| `--debug` | Build the Debug configuration |
| `--no-launch` | Build, stage and sign only |

Signing uses `PLUCK_SIGN_IDENTITY` if set, otherwise the first *Apple Development* or *Developer ID Application* identity in your keychain from team `PLUCK_TEAM_ID` (default `YOURTEAMID`), otherwise an explicit ad-hoc signature.

## Permissions

Pluck needs exactly one permission: **Accessibility**. It uses it to read the selected text and its position on screen, to observe selection changes, to write a result back when you choose an action, and to send the standard Copy and Paste commands in apps that don’t share their selection directly.

Pluck does **not** request Screen Recording, Input Monitoring, Automation (Apple Events), Full Disk Access, Contacts, Calendars, Location, Camera, Microphone or notifications. It doesn’t take screenshots, use text recognition or install a keyboard event tap. The signed app carries **no entitlements** at all (hardened runtime on, sandbox off), so macOS wouldn’t grant it Apple Events or device access even if it asked. Reading window owners to find an app’s real process uses window *owner IDs* only, which needs no permission.

The onboarding explains all of this: what Accessibility lets Pluck do, what Pluck never does, step-by-step instructions for turning access on, and how to add apps and websites to the exception list.

On first launch the onboarding window explains this and offers **Request Access**, which shows the official macOS prompt once. Turn Pluck on in System Settings › Privacy & Security › Accessibility; the onboarding page and Settings › Privacy update live. Without access Pluck keeps running in the menu bar (the icon shows a small dot) so you can finish later.

### Accessibility after rebuilding

macOS ties the Accessibility permission to an app’s code signature. An **ad-hoc signature changes with every build**, so after rebuilding, System Settings may still show Pluck switched on while macOS no longer trusts the new copy. Pluck detects this (“Access needs renewing”) and offers a fix:

1. Settings › Privacy (or the onboarding window) › **Reset Pluck’s Entry**, then allow Pluck when asked; or
2. In System Settings › Privacy & Security › Accessibility, select Pluck, click **−**, then add `/Applications/Pluck.app` again with **+**; or
3. From Terminal: `tccutil reset Accessibility com.macloving.pluck`, then relaunch Pluck.

Keep the app at one location — moving it also invalidates an ad-hoc grant.

**With a developer certificate this doesn’t happen.** `build_and_run.sh` signs with the first *Apple Development* or *Developer ID Application* identity in your keychain (a free personal-team certificate from Xcode works). The designated requirement then names the certificate instead of one build’s hash, so Accessibility stays granted across rebuilds and reinstalls; only the first switch from ad-hoc signing needs one more approval. Set `PLUCK_SIGN_IDENTITY` to choose a specific identity, or `-` to force ad-hoc signing.

## Using Pluck

- **Pointer:** select text by dragging, double-clicking or Shift-clicking. The Quick Strip appears above the selection (below it when there’s no room), never covering the text. Click an action, or **•••** for the Action Shelf.
- **Keyboard:** press **⌃⌘P** (configurable). The strip appears for the current selection with the first action highlighted. **← →** or **Tab** move, **↑/↓** open the shelf in the direction it grows and move within it, **Return** or **Space** runs the highlighted action, **Escape** closes the shelf or the strip. Focus returns to your app.
- **No selection:** in editable text with nothing selected, the shortcut offers **Paste** and **Paste as Plain Text**.
- **Apps that don’t share selections:** the shortcut briefly sends Copy to read the selection, then restores your clipboard if nothing else changed it. Automatic appearance never does this.
- The strip hides when you click elsewhere, scroll, start typing, switch apps, change the selection, or move the pointer away (tolerance configurable).
- **Menu bar:** status, Show Quick Strip, Pause for 15 Minutes, Pause in *Current App*, Settings…, Quit. Reopening Pluck from Finder opens Settings — useful if you hide the menu-bar icon.

## Actions

**Any selection:** Copy (keeps rich text), Copy as Plain Text, Search Web, Look Up, Share, Count (words · characters · lines), Copy Shell-Escaped.

**Editable selections:** Cut, Delete, Replace with Clipboard, Uppercase, Lowercase, Capitalize Words, Sentence Case, Title Case, Trim Whitespace, Collapse Whitespace, Join Lines, Sort Lines, Wrap in Quotes, Wrap in Parentheses, Markdown Code, Markdown Bold, Markdown Link.

**Contextual:** Open Link (one safe http/https link), Open All Links (several; asks first), Compose Email (one address), Reveal in Finder (existing path), Open in Maps (postal address), Format JSON / Minify JSON (valid object or array), URL Encode / URL Decode, Calculate (strict arithmetic).

**Links** are recognized with or without `https://` for every real top-level domain (`formkit.app`, `vercel.dev`, `claude.ai`, `docs.example.store/path`); the list comes from IANA and is refreshed with `./script/update_tlds.sh`. Bare domains open over HTTPS. Scheme-less names that are usually files — `README.md`, `main.rs`, `install.sh`, `Package.swift`, capitalized `Safari.app` — are not treated as links; write them with `https://` or `www.` if you mean the website.

**Spelling:** select a misspelled word in editable text and up to three corrections appear as words at the front of the Quick Strip, followed by Copy and Cut. Click one (or highlight it with the keyboard and press Return) to correct the word in place. Corrections come from the macOS spell checker on this Mac, in an explicit language (Settings › General › Spelling; *System* uses your first preferred language) — automatic language detection is unreliable for single words and made common typos like “teh” count as correct. A misspelled word with no guesses (e.g. random letters) shows a muted **No suggestions** label. Spelling is offered only in editable text. Turning off *Spelling* in the Action Deck turns this off.

Context only decides which actions are eligible; the remaining actions always keep the order you set. Transformations that wouldn’t change the text are hidden. In read-only text, JSON and URL encoding actions copy their result instead of editing.

**Replacing text:** Pluck first sets the selected text directly through Accessibility and reads it back to confirm, then re-selects the result so actions can be chained. If an app doesn’t allow that, Pluck places the result on the clipboard, confirms your app is frontmost, sends Paste, and restores your original clipboard (every representation) — unless you or another app changed the clipboard in the meantime. Copy and Cut are deliberate clipboard changes and are never restored.

**Title Case rules** (local and deterministic): first and last words are capitalized; *a, an, and, as, at, but, by, en, for, if, in, nor, of, off, on, or, per, so, the, to, up, via, vs, v, yet* stay lowercase elsewhere; a word after a colon, dash or opening quote is capitalized; words with interior capitals or all caps (iPhone, NASA), and words containing digits, `@`, `/`, `_` or dotted names (example.com) are left alone; hyphenated parts are capitalized individually.

**Calculate** accepts numbers, `+ − × ÷ * / % ^`, parentheses and an optional trailing `=`. It is a small parser written for Pluck — nothing is evaluated by a shell or interpreter. Text that only looks like arithmetic (dates, phone numbers, version numbers) is ignored.

### Your own actions

Settings › Action Deck › **+** creates data-only actions — no scripts or plug-ins:

- **Web Search** — a URL template with `{selection}`
- **Open URL** — a validated URL template (`{selection}` optional)
- **Wrap Text** — literal text before and after
- **Transform Text** — a sequence of built-in transformations
- **Run Shortcut** — passes the selection to an installed Apple Shortcut. Pluck asks before the text leaves its local pipeline (can be turned off per action) and shows any text the Shortcut returns with Copy/Replace buttons.

URL templates may only use `http`, `https`, `mailto`, `maps` and `dict`; `{selection}` can’t be placed in the scheme or host, and the selection is always percent-encoded.

### Organizing the Action Deck

The organizer is a native list: check boxes enable actions, drag rows to reorder, drop rows onto another section to move them between the top level and **stacks** (named groups shown in the shelf), or use the context menu’s **Move To**. Choose *Quick Strip* or *Action Shelf only* per action, rename custom actions and pick their SF Symbol, duplicate or delete them, search, and **Restore Defaults**. Every change supports Undo/Redo (⌘Z / ⇧⌘Z or the toolbar buttons). The live preview shows the resulting strip for sample text.

**Profiles** give individual apps their own deck, exclude apps entirely, and hide the strip for window titles that match a wildcard pattern (`*` any text, `?` one character, whole-title, case-insensitive). Password managers, login and authentication prompts are always excluded.

### Exceptions: apps and websites

Pluck appears in every app and on every website by default — Safari, Chrome, Brave, Edge, Arc, Firefox, ChatGPT, Claude, Gemini in a browser, Mail, Slack and so on. To keep it out of somewhere:

- **Quick way:** open the app or website, click the Pluck menu-bar icon and choose **Pause in <app>** or **Pause on <site>**. Choose it again to undo.
- **Settings › Profiles › Excluded Apps:** *Exclude App* → the current app or *Choose App…*.
- **Settings › Profiles › Excluded Websites:** type a domain (`example.com`, or paste a full address) and click **Add Website**, or click **Add <current site>**. A domain covers its subdomains (`example.com` also covers `mail.example.com`, but not `notexample.com`). Each entry has a checkbox to switch it off without deleting it.
- **Window Title Rules** hide the strip for matching window titles.

Website rules work in any browser that exposes its page address to Accessibility (`AXURL` on the web area — Safari, every Chromium browser and Firefox do). Pluck reads only the page’s **host name**, only while at least one website rule is on (and when you open the menu-bar menu in a browser, to offer *Pause on <site>*). The host is never logged or saved unless you add it as an exception. Selections outside the page itself — the address bar, a sidebar — are matched against the site shown in that browser window.

## Apple Intelligence

Pluck uses Apple Intelligence’s on-device language model through Apple’s **Foundation Models** framework (macOS 26, Apple silicon, Apple Intelligence turned on). Nothing is sent to a server — not even Apple’s Private Cloud Compute — and no extra permission or entitlement is needed. When Apple Intelligence is unavailable (unsupported Mac, turned off, model still downloading, or a spelling language it doesn’t support), the AI features hide themselves, Settings › Intelligence explains why, and spelling keeps using the dictionary.

**Grammar checking with Harper.** [Harper](https://github.com/automattic/harper) (Apache 2.0) is an open-source grammar checker built from `Vendor/HarperFFI` (a small Rust wrapper that returns JSON with UTF-16 ranges) into Pluck's own XPC helper, `Contents/XPCServices/PluckGrammar.xpc`. Harper holds about 120 MB of dictionaries once it has run and can't release them, so the helper starts on the first check (about 230 ms) and exits after three idle minutes; Pluck itself stays small. It needs no Apple Intelligence, works offline and checks a long paragraph in about 4 ms. It covers English in the US, UK, Canadian, Australian and Indian variants, following your spelling language.
- Selecting several words of editable text offers **Fix N issues** in the strip at once, with a preview of each change (“Grammar check”). From there, **Check with Apple Intelligence** runs a fuller proofread.
- A single flagged word gets Harper's fix as a chip (“has” → “have”, “a” → “an”).
- **Proofread** and the rewrite actions pass Harper's findings to Apple Intelligence as hints, alongside the dictionary's. In testing this lifted Apple's exact fixes from 33 to 34 of 40 and precision from 0.84 to 0.87.
- Harper's *spelling* guesses aren't used: they were sometimes wrong in testing (“untill” → “distill”), so spelling stays with the dictionary and Apple Intelligence.
- Turn it off in Settings › Intelligence › Grammar Checking.

**Smarter spelling.** The dictionary still finds candidates; the model only *chooses*:
- a misspelled word’s suggestions are re-ranked for the sentence around it (“Gemeni” → Gemini, “recieve” → receive);
- correctly spelled wrong words from a list of well-known confusables (their/there/they’re, your/you’re, its/it’s, lose/loose, then/than, affect/effect and ~50 more) are caught and the right one is offered.

Restricting the model to a fixed set of options matters: asked open-endedly, the small on-device model “corrected” correct words and invented replacements. With options it chose correctly in 9 of 10 test sentences and never invented a word.

**Writing actions** (strip and the *Writing* stack of the shelf): **Proofread**, **Professional**, **Friendly**, **Concise**, **Improve Clarity** and **Ask to Rewrite…** (type any instruction). Results stream into a preview card under the strip with every change highlighted (insertions underlined, deletions struck through). Nothing changes until you click **Replace**; **Copy** and **Try Again** are always there, and tone rewrites have a tone switcher. Proofreading passes the dictionary’s findings to the model as hints, which is what lets it fix proper-noun typos it would otherwise keep. Long text is processed paragraph by paragraph (up to 12,000 characters). **Learn Word** adds a flagged word to your personal words.

**When it runs** (Settings › Intelligence): *Smart* (default — single words automatically, sentences when you choose an action), *Automatic* (also proofreads every editable multi-word selection in the background and offers “Fix N issues” in the strip), or *On Demand* (only when you choose an action).

**Next-word prediction** (off until you turn it on): after a short pause in typing (0.5 s by default, adjustable), Pluck reads the text just before the cursor and shows up to three words as grey ghost text right after it, inside the field. **Tab** inserts them, **⇧Tab** inserts the next word only (the rest stays offered); any other key hides them. Pluck can't draw inside another app, so the ghost text is a transparent, click-through overlay placed at the cursor and sized to the field's font (reported by the app, or estimated from the cursor height). Where it can't be shown inline — the app gives no cursor position, there's text after the cursor on the line, or the words don't fit before the field's edge — a small bubble under the cursor is used instead (click it to insert). The accept keys are registered only while a suggestion is visible, so Tab indents and moves focus normally the rest of the time, and no keystroke interception (Input Monitoring) is needed. Both keys can be changed in Settings › Intelligence (Tab, arrows, function keys or any ⌘/⌃/⌥ combination). Prediction skips password fields, secure input, excluded apps and websites, apps you list, input-method composition (Chinese, Japanese, Korean…) and mid-word edits. Text is inserted through Accessibility, or a clipboard-preserving paste in apps that don’t accept direct edits. Measured on this Mac: ~0.3 s per prediction.

**Prediction engines** (Settings › Intelligence › Next-Word Prediction): **Apple Intelligence** (default, built in) or **Qwen 2.5 (open model)** — Qwen 2.5 0.5B base, Apache 2.0. Choosing Qwen offers a **Download…** button; nothing is fetched until you click it.
- *Source:* Qwen’s official repository, `huggingface.co/Qwen/Qwen2.5-0.5B`, pinned to revision `060db649…`. Each file (about 1 GB in total) is checked against the checksum Qwen publishes (SHA-256 for the weights, Git blob hashes for the rest); a mismatch discards the file. Nothing about you or your text is sent.
- *Preparation:* the official full-precision weights are converted on your Mac into a 4-bit MLX model (about 280 MB, the same conversion mlx-community publishes), then the download is deleted. Models live in `~/Library/Application Support/Pluck/Models`, excluded from backups; **Remove** deletes them.
- *Running:* Apple’s open-source MLX framework runs the model inside Pluck on the GPU. It loads when you start typing (~0.6 s) and unloads after five idle minutes (~300 MB while loaded). A prediction takes 20–50 ms.
- *Quality:* base models continue text instead of answering it, and report how sure they are. Pluck shows Qwen’s suggestion only when its confidence is at least 15%. A half-typed word is “healed”: it is removed from the prompt and the model must continue with exactly what you typed, which avoids completions like “tomor” → “tomorow”.
- *Measured* on 50 everyday sentence starts: Apple Intelligence 24/50 first-word correct at ~300 ms; Qwen through Pluck’s real path 35/50, and **90% correct among the suggestions it chose to show**, at ~50 ms in a debug build.

**Style memory** (on by default; learns phrases from Pluck only unless you choose otherwise):
- *Personal words* — names, brands and jargon you add or teach with Learn Word; never flagged, kept exactly as written by rewrites.
- *Accepted corrections* — fixes you choose lead next time.
- *Frequent phrases* — used to complete predictions instantly and to steer the model. Learn from: **Off**, **From Pluck Only** (accepted predictions, applied rewrites, chosen corrections — never what you type yourself), **From Everything I Type** (finished sentences in any editable field except secure fields and exceptions), or **From Apps I Choose**. Numbers, links, email addresses and handles are never stored.
- *Tone preference* — which rewrite tones you pick most.
- Retention: **30 days**, **90 days** (default) or **until cleared**; words you add yourself never expire. Every entry is listed in Settings › Intelligence with delete buttons and **Clear Style Memory**.
- Stored at `~/Library/Application Support/Pluck/StyleMemory.pluckmemory`, encrypted with AES-GCM (CryptoKit). The 256-bit key lives in a separate owner-only file (`Keys/StyleMemory.key`); both are excluded from backups. The login keychain would normally hold the key, but ad-hoc-signed builds change signature on every update and macOS would then ask for your login password before Pluck could read its own key.

## Privacy

- Selected text exists only in memory while the strip is open. It is never written to preferences, logs or diagnostics, and is saved only when you let the style memory learn from it (see above).
- Apple Intelligence features run on-device; no text is sent anywhere.
- All transformations, counts, detection, JSON formatting and calculations run locally.
- Text leaves Pluck only when you choose an action that sends it (Search, Maps, Share, Mail, a web action or a Shortcut); those are marked with ↗.
- Pluck stays silent in secure text fields, whenever Secure Event Input is active, in excluded apps and while the screen is locked.
- Diagnostics are local, capped, and redacted (text, URLs, file paths, email addresses and window titles are stripped). Export or reset them in Settings › Privacy.
- No accounts, analytics or telemetry. Pluck makes two kinds of network request: Sparkle's update check against macloving.app, and the optional Qwen model download (below), started by you in Settings › Intelligence.

## Architecture

```
Pluck/App                    Composition root (AppEnvironment), app delegate, menu bar scene, window navigation
Pluck/Models                 Value types: SelectionSnapshot, actions, deck configuration, preferences, state
Pluck/Services/Accessibility AccessibilityService (actor on its own serial queue), AXObserverSession,
                             SelectionMonitor, GlobalEventMonitor, ScreenCoordinateSpace,
                             SelectionGeometryResolver, QuickStripPlacement, SelectionEligibilityPolicy
Pluck/Services/Actions       ActionRegistry, ActionResolver, ActionExecutor, TextReplacer, TextTransformer,
                             TitleCaser, JSONFormatter, ArithmeticEvaluator, URLSafetyPolicy, URLTemplate,
                             content detectors, ShortcutRunner
Pluck/Services/Pasteboard    PasteboardClient, PasteboardTransaction, ClipboardCopyFallback
Pluck/Services/Persistence   ConfigurationFileStore (atomic, backed up), ConfigurationMigrator (versioned schema)
Pluck/Services/System        HotKeyController, LaunchAtLoginController, KeystrokeSender, KeyCodeResolver, …
Pluck/Stores                 ConfigurationStore, PermissionStore, AppRuleStore, DiagnosticsStore,
                             QuickStripStateMachine, QuickStripCoordinator
Pluck/Views                  QuickStrip (NSPanel bridge + SwiftUI), Onboarding, Settings, Components, MenuBar
PluckTests                   Swift Testing suites with fakes for pasteboard, keystrokes, workspace and targets
SelectionLab                 Separate developer app with every kind of test text (never inside Pluck.app)
script                       build_and_run.sh, dev_run.sh, assets/render_icons.swift
```

- **Concurrency:** Swift 6 with strict concurrency. `AXUIElement` and `AXObserver` values never leave `AccessibilityService`, an actor whose executor is a dedicated serial dispatch queue; callers receive immutable `Sendable` snapshots and opaque element tokens. Every Accessibility call uses a 250 ms messaging timeout, so a hung app can’t block Pluck. Observer callbacks land on the main run loop and forward value-only events.
- **Selection pipeline:** a mouse-up that ends a drag, double-click or Shift-click schedules a capture at 20, 75 and 185 ms (for apps that update Accessibility asynchronously). Each capture carries a generation number; anything older than the current generation is discarded, and the Quick Strip state machine rejects stale generations too. There is no polling loop.
- **Quick Strip:** one reusable non-activating `NSPanel` (borderless, transient, all Spaces, full-screen auxiliary, outside the window cycle) hosting SwiftUI. It only becomes key in keyboard mode. All glass shapes live in one `GlassEffectContainer`; the overflow bead and the shelf share a `glassEffectID` so one morphs into the other. The entrance is a 160 ms unfold out of a fine luminous “selection thread”; Reduce Motion (or Pluck’s own setting) replaces it with a short fade, and Reduce Transparency swaps glass for an opaque, high-contrast surface.
- **Coordinates:** Accessibility/Quartz (top-left origin) and AppKit (bottom-left origin) are converted only in `ScreenCoordinateSpace`. Placement clamps to the visible frame of the display that contains the selection, including displays with negative origins.
- **State:** `QuickStripStateMachine` models hidden, awaiting, presenting, pointer/keyboard modes, expanded shelf, executing, showing result, dismissing, suspended and permission-blocked states explicitly.
- **Configuration:** one versioned JSON file in `~/Library/Application Support/Pluck/`, written atomically with the previous good copy kept as a backup. Unreadable files are quarantined, never silently lost; older schemas are migrated.

## App icon

`Pluck/Resources/AppIcon.icon` is an Icon Composer document: the designed artwork (`Assets/art.png`) with macOS drawing the rounded square and its Liquid Glass edge. `Assets.xcassets/AppIcon.appiconset` carries the classic sizes, rendered from that document; three template PDFs provide the menu-bar glyph (normal, paused, needs-attention). `script/assets/render_icons.swift` generates all but the artwork:

```bash
swift script/assets/render_icons.swift Pluck/Resources
```

## Distribution note

This is a local build. The App Sandbox is **off** because Pluck must read and write other apps’ selections through Accessibility and post standard Copy/Paste commands. The hardened runtime is on. Distributing Pluck (Developer ID signing, notarization, possibly a sandboxed architecture with a helper) would need a separate security review; none of that has been done here.

## Electron apps and multiple app instances

Some launchers (for example profile managers that run several copies of Claude Desktop) start apps outside Launch Services, which then reports no process identifier for them. Pluck resolves the real process from the frontmost window’s owner at each selection and binds to it, and asks Electron apps to turn on their accessibility tree (`AXManualAccessibility`). Launch Services sometimes also lists a second, empty entry for an app (no process, no bundle location — seen with the ChatGPT app); Pluck resolves those through a live instance with the same bundle identifier. `AXEnhancedUserInterface` is deliberately not set: it changes window behaviour in the target app and the Chromium apps tested don’t need it. The very first selection right after an Electron app starts can miss while its tree is built.

## Known limitations

See `LOCAL_TEST_REPORT.md` for what was verified on this Mac. In short: cross-app selection depends on what each app exposes through Accessibility. Apps that expose text but not its position get a strip near the pointer; apps that expose neither work only through the shortcut’s copy fallback; some apps (games, canvas-based editors, remote-desktop windows) can’t be supported at all.
