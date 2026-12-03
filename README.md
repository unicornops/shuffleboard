<p align="center"><img src="icon_source.svg" width="128" height="128" alt="Shuffleboard icon: three lanes on wooden deck boards, with pucks as cards"></p>

# Shuffleboard

**An unofficial native macOS client for [Nextcloud Deck](https://github.com/nextcloud/deck).** Shuffle the cards on your Deck boards from a fast, native Mac app.

> Shuffleboard is an independent project. It is not the official Nextcloud client and is not affiliated with or endorsed by Nextcloud GmbH. For official Nextcloud apps, see [nextcloud.com/install](https://nextcloud.com/install/).

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask unicornops/tap/shuffleboard
```

Or download the DMG from the [latest release](https://github.com/unicornops/shuffleboard/releases/latest). Shuffleboard needs macOS 14 or later and is signed and notarized. From version 0.16.0 it keeps itself up to date (**Shuffleboard → Check for Updates…**); with Homebrew, earlier versions upgrade with `brew upgrade --cask shuffleboard`.

> **Releases and pre-releases.** Since version 0.17.2, each new version is first published as a [pre-release](https://github.com/unicornops/shuffleboard/releases). Pre-releases are work in development: they pass the automated tests but haven't been tested by hand yet, and installed copies and Homebrew never update to them. A version becomes a full release only after it has been manually verified, starting with 0.17.4. Releases before 0.17.2 were published straight away, without that manual check.

### Why "Shuffleboard"?

It's a board where you shuffle cards around, and shuffleboard is the game played on a ship's deck. The name nods to Deck without borrowing it: [Nextcloud's trademark guidelines](https://nextcloud.com/trademarks/) ask third-party clients not to use "Nextcloud" in their name, and we'd rather respect the project that makes this app possible. Until October 2026 this app was called "Nextcloud Deck for macOS", which used Nextcloud's trademark in a way it shouldn't have.

### Upgrading from "Nextcloud Deck for macOS"

Shuffleboard has a new app identity (bundle ID `ie.unicornops.shuffleboard`), so macOS treats it as a new app:

1. In the old app, choose **Sign Out** from the account menu. This revokes its app password on your server (in versions that support it). Otherwise, remove the old device under **Nextcloud → Settings → Security**.
2. Delete the old `NextcloudDeck.app`.
3. Open Shuffleboard and sign in once.

Your boards live on your Nextcloud server, so nothing is lost. The old app's Keychain entry can be removed in Keychain Access (search for `nextclouddeck`).

## Screenshots

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/board-dark.png">
  <img src="docs/screenshots/board-light.png" alt="A board with lists of cards showing labels, due dates, checklists and assignees" width="720">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/card-dark.png">
  <img src="docs/screenshots/card-light.png" alt="Editing a card: title, description checklist, due date and assignees" width="720">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/sharing-dark.png">
  <img src="docs/screenshots/sharing-light.png" alt="Sharing a board with a person and a group" width="720">
</picture>

The screenshots are taken by the end-to-end UI tests from demo data (see [End-to-end tests](#end-to-end-tests)).

## Features

- **Sign in** with your Nextcloud server URL: the app opens your browser to sign in (including two-factor authentication) using [Nextcloud Login Flow v2](https://docs.nextcloud.com/server/latest/developer_manual/client_apis/LoginFlow/index.html), receives an app password and stores it securely in the system Keychain, readable only by Shuffleboard and only on this Mac. Signing out revokes the app password. Type the server's name (`cloud.example.com`, with `:port` or `/sub-folder` if it has them) or paste any page of it from your browser; the app connects over HTTPS only, and if signing in doesn't work it reads the server's public status to say why (no server there, not Nextcloud, maintenance mode, an untrusted certificate…).
- **Multiple accounts:** sign in to more than one account, on one server or several, with **Add Account…** in the account menu, and switch between them there. Each account's app password is kept in the Keychain; signing out of one revokes only its app password and switches to the next.
- **Boards** listed in the sidebar; switch between them to focus on one board at a time. Rename a board or change its colour with **Edit Board…** in its context menu, or the pencil next to its title. **Duplicate…** copies a board's lists and labels, and optionally its cards. Deleted boards go to **Recently Deleted** at the bottom of the sidebar, where you can restore them until the server clears deleted items (Deck 1.17 or later).
- **Kanban board view**: stacks as columns, cards in each column. Create lists (stacks) and cards, open cards to edit title, description, start and due dates (start dates need Deck 1.18 or later). Rename a list by double-clicking its title, or with **Rename List** in its menu.
- **Labels:** add labels to cards from the card sheet (**Add Label**); rename, recolour and delete a board's labels with the **Labels** button in the board's header.
- **Comments** on cards, with **@mentions**: type `@` in a comment to pick one of the board's members (arrow keys and Return or Tab, or click). They get a Nextcloud notification, and mentions are shown by name.
- **Card activity:** the card's history below its comments, newest first, as the web UI shows it: who created, renamed, moved or changed it, and when. It comes from Nextcloud's Activity app, so it's left out on servers without it.
- **Search all boards:** the search field at the top of the sidebar (⇧⌘F) finds cards on every board, archived ones too, by title, description, label or assignee, with results grouped by board. Click a result, or use the arrow keys and Return, to open its board and the card; an archived card opens the board's archived cards. Escape clears the search. The filter in the toolbar (⌘F) still filters the open board.
- **Notifications** for due dates, for the same cards Deck itself notifies you about (cards assigned to you, every card on your own unshared boards, or what you chose in a board's notification setting): a reminder a day before a card is due and another when it's due, and a notification when someone assigns you a card. When Shuffleboard starts, one notification sums up the cards already overdue ("3 cards are overdue"). Click a notification to open the card. Done and archived cards get none, and nothing is shown twice. Shuffleboard asks for permission the first time it has something to show. Turn either kind off in **Shuffleboard → Settings…**. Due date reminders are scheduled ahead, so they arrive even after you quit; new assignments are noticed while the app is open. Reminders are for the account you're using. If they don't arrive, `log show --last 1h --predicate 'subsystem == "ie.unicornops.shuffleboard" AND category == "Reminders"' --info` shows what the app found (counts only).
- **Settings** (**Shuffleboard → Settings…**, ⌘,): how often to check for changes made elsewhere (every 30 seconds to every 15 minutes, or never) and whether to check when the app comes to the front; which account to open at launch, when you have more than one; which notifications to show; and whether to check for, download and install updates automatically. Changes apply straight away.
- **Works offline:** Shuffleboard keeps a copy of each account's boards on your Mac, with the lists and cards of the boards you've opened, so it opens straight away on the board you had open and then catches up with the server. When the Mac is offline or the server can't be reached, a banner says so and how old the copy is, and the boards stay on screen read-only: editing is off until the connection is back, which Shuffleboard checks every 15 seconds (or click **Try Again**). Comments and attachments aren't kept. The copy is in the app's Application Support folder, readable only by you, left out of backups and deleted when you sign out of the account; it never contains your app password.
- **Boards in their own windows:** open a board in a new window from its menu in the sidebar (**Open in New Window**), by ⌘-clicking it, or with **File → New Window** (⌃⌘N), to see boards side by side. Each window has its own board, selected card and filter; windows on the same board show the same lists, so a change in one shows in the other straight away. Windows come back with their boards when the app is reopened.
- **Undo and redo:** **Edit → Undo** (⌘Z) takes back the last change you made in the window, and **Redo** (⇧⌘Z) makes it again; the menu says what it is ("Undo Move Card"). That covers moving a card (by dragging, from the keyboard, or to a board in another window), archiving and unarchiving it, marking it done or not done, changes saved from its sheet (renaming it, its description and dates), adding or removing a label, assigning or unassigning someone; renaming or moving a list; and renaming, recolouring or deleting a board. Undoing changes the server, one change at a time in the order you asked: if the card was changed or deleted somewhere else in the meantime, the banner says it couldn't be undone and leaves it as it is. Each window keeps its own list of changes, which it forgets when it opens another board or closes, when you switch accounts, and while the server can't be reached. In a text field, ⌘Z undoes your typing as before. Comments, attachments and ticked checklist items have their own controls and aren't on the list. Deck can't restore deleted cards or lists through its API, so deleting those still can't be undone in Shuffleboard (restore them from Deck in your browser).
- **Keyboard:** the arrow keys select a card on the board (outlined) and Return opens it; the **Card** menu acts on the selected card. Every command is in the menu bar, so VoiceOver and Full Keyboard Access reach them too:

  | Command | Shortcut |
  |---|---|
  | File → New Card (in the selected card's list) | ⌘N |
  | File → New List… / New Board… | ⇧⌘N / ⌥⌘N |
  | File → New Window | ⌃⌘N |
  | File → Refresh | ⌘R |
  | Edit → Undo / Redo | ⌘Z / ⇧⌘Z |
  | Edit → Filter Cards | ⌘F |
  | Edit → Search All Boards | ⇧⌘F |
  | Card → Open Card | ⌘O or Return |
  | Card → Mark as Done / Not Done | ⇧⌘C |
  | Card → Archive Card | ⌃⌘A |
  | Card → Delete Card… | ⌘⌫ |
  | Card → Move Up / Move Down | ⌥⌘↑ / ⌥⌘↓ |
  | Card → Move to Previous List / Next List | ⌥⌘← / ⌥⌘→ |
  | View → Previous Board / Next Board | ⌘[ / ⌘] |
  | View → the first nine boards | ⌘1 … ⌘9 |

  Moving cards is off while the board is filtered, as dragging is.
- **Shortcuts:** Shuffleboard's actions in the Shortcuts app: **Add Card** (to a list on a board, with a description and due date if you like; without a list, it goes in the board's first list), **Find Cards** (containing some words, due before a date, assigned to you, on one board; done cards only if you ask), **Mark Card as Done** (or not done), **Open Board** and **Open Card**. Find Cards gives the cards to the rest of the shortcut, with their title, description, due date, list and board. The actions use the account of the board or card you pick; Find Cards searches the account you're using in Shuffleboard unless you choose another. They work whether or not Shuffleboard is open (macOS starts it to run them), and say so plainly when you're signed out or the server can't be reached.
- **Automatic updates** with [Sparkle](https://sparkle-project.org): Shuffleboard checks for new releases and installs them, or use **Shuffleboard → Check for Updates…**. Every update is verified against the app's EdDSA public key.
- Built with **SwiftUI** and follows current macOS design (toolbars, sidebar, materials).

## Translations

Shuffleboard is in English, and ready to be translated: all its text is in a String Catalog (`Shuffleboard/Localizable.xcstrings`), counts have plural forms, and dates and numbers follow your Mac's language and region. Translations are welcome as pull requests to the catalog; [CONTRIBUTING.md](CONTRIBUTING.md#translating-shuffleboard) explains how, and how to keep new code translatable.

## Requirements

- macOS 14.0+
- Xcode 15+ (to build)
- A Nextcloud server with the [Deck](https://apps.nextcloud.com/apps/deck) app installed.

## Developer tooling

The project uses several tools to enforce code quality. Every pull request runs `swiftformat --lint` and `swiftlint lint --strict` (any warning fails), using the versions pinned in `.github/workflows/pr-validation.yml` (SwiftFormat 0.63.1, SwiftLint 0.65.1). Install them all with Homebrew:

```bash
brew install pre-commit swiftformat swiftlint pmd
pre-commit install && pre-commit install --hook-type commit-msg
```

| Tool | Purpose | Config |
|------|---------|--------|
| [SwiftFormat](https://github.com/nicklockwood/SwiftFormat) | Code formatting | `.swiftformat` |
| [SwiftLint](https://github.com/realm/SwiftLint) | Style & lint rules | `.swiftlint.yml` |
| [PMD](https://pmd.github.io) | Static analysis + copy-paste detection | `pmd-ruleset.xml` |
| [pre-commit](https://pre-commit.com) | Runs all checks before each commit | `.pre-commit-config.yaml` |
| `scripts/i18n/` | Hard-coded user-facing strings, and the String Catalog against the code ([CONTRIBUTING.md](CONTRIBUTING.md#what-the-checks-catch)) | — |

### PMD

PMD runs two checks on every commit and on every pull request:

- **Static analysis** (`pmd check`) — all four built-in Swift rules:
  - `ProhibitedInterfaceBuilder` — flags accidental `@IBOutlet`/`@IBAction` usage in this pure-SwiftUI app.
  - `UnavailableFunction` — ensures `@available(*, unavailable)` stubs call `fatalError()`.
  - `ForceCast` — prohibits `as!` which can crash at runtime.
  - `ForceTry` — prohibits `try!` which suppresses structured error handling.
- **Copy-paste detection** (`pmd cpd`) — finds duplicated blocks of 50+ tokens across all Swift source files.

To suppress a specific PMD violation in source (use sparingly, with a reason):

```swift
let value = foo as! Bar // NOPMD - safe: type is guaranteed by the API contract
```

Run PMD locally at any time:

```bash
# Static analysis
pmd check --rulesets pmd-ruleset.xml --dir Shuffleboard --format text

# Copy-paste detection
pmd cpd --minimum-tokens 105 --dir Shuffleboard --language swift --format text
```

## Build and run

1. Open `Shuffleboard.xcodeproj` in Xcode.
2. Select the **Shuffleboard** scheme and a Mac destination.
3. Press **Run** (⌘R).

Or from the terminal:

```bash
xcodebuild -scheme Shuffleboard -configuration Debug -destination 'platform=macOS' build
open ~/Library/Developer/Xcode/DerivedData/Shuffleboard-*/Build/Products/Debug/Shuffleboard.app
```

### Running tests

Unit tests live in `ShuffleboardTests/` and run inside the app. Press **⌘U** in Xcode, or:

```bash
xcodebuild test -scheme Shuffleboard -destination 'platform=macOS' CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=
```

They never touch the real Keychain or a real server: `AppState` takes an in-memory `CredentialStore` and a `URLSession` that talks to `StubURLProtocol`. They run on every pull request.

### End-to-end tests

The end-to-end tests run the app against a real Nextcloud server with the Deck app, so they catch the server behaving differently from what the unit tests assume. There are two kinds:

- **API tests** (`ShuffleboardTests/Server*`): every Deck endpoint the app uses through `DeckAPI`, `AppState`'s sign-in, multiple accounts, card moves and sign-out, and the Shortcuts actions (Add Card, then Find Cards and Mark Card as Done on the card it added). One test signs in with Login Flow v2 for real, approving it on the server's own login and grant pages. `ServerMaintenanceTests` run on their own, with the server in maintenance mode: what a signed-in app and signing in show then (#215).
- **UI tests** (`ShuffleboardUITests`, scheme `ShuffleboardUITests`): the app driven through its windows. They create lists and cards, drag a card to another list, edit a card, comment and mention someone, share a board, open boards in more windows, switch accounts and sign out, and keep showing a board read-only while the server is away (through Caddy's admin API on `localhost:2999`). Each test checks the result on the server, not just on screen.

The scripts in `scripts/e2e/` start a throwaway server without Docker. Nextcloud runs on PHP's built-in server behind [Caddy](https://caddyserver.com), which serves it at `https://localhost:8443` with its own local CA, and uses SQLite. Everything lives in `build/e2e`. You need PHP 8.3 or 8.4 and Caddy (`brew install php@8.4 caddy`).

```bash
scripts/e2e/start-server.sh   # Nextcloud (NEXTCLOUD_VERSION=latest, 35 or 35.0.1) with the newest Deck for it (or DECK_VERSION=1.19.0)
scripts/e2e/trust-ca.sh       # trust the server's local CA for TLS only (asks to confirm, then for your password)
scripts/e2e/seed.sh           # demo boards, users alice and bob, the group "family"
scripts/e2e/test.sh api       # or: test.sh maintenance, test.sh ui, test.sh screenshots
scripts/e2e/maintenance.sh on # and off: maintenance mode, to try the app by hand (test.sh maintenance does it itself)
scripts/e2e/stop-server.sh    # also untrusts the CA and deletes its key (or run scripts/e2e/untrust-ca.sh)
```

Real servers differ from that one in many ways, so there's a second, **realistic** profile (`E2E_PROFILE=realistic`): nginx and php-fpm with Nextcloud's recommended config and pretty URLs, MariaDB, APCu and Redis for caching and file locking, background jobs, Nextcloud installed at `https://localhost:8443/nextcloud`, and app store apps many servers have (Talk, Calendar, Contacts, Tasks, Notes, Group folders, Forms, Polls, Collectives, two-factor TOTP). Its seed adds a board with 300 cards. It also needs `brew install nginx mariadb redis` and the PHP extensions `pdo_mysql`, `apcu` and `redis` (`start-server.sh` checks them with `check-php.sh`: without APCu, the server installs but every request fails with a 500); use a separate `E2E_DIR` for it.

When a request has a parameter in both the URL and the body, servers differ in which value wins (#131). The minimal profile installs the `e2e_early_params` test app, so the URL's value wins; `E2E_EARLY_PARAMS=0` leaves it out, so the body's value wins. The realistic profile leaves it out by default, so its apps decide. The tests have to pass all three ways.

Cards' history comes from the Activity app (#164), which Nextcloud ships enabled; `E2E_ACTIVITY=0` turns it off, so the tests see a server without it.

The local CA's private key lives in `build/e2e/caddy/pki`, and while the CA is trusted anything that can read it can make certificates your Mac accepts. `trust-ca.sh` therefore limits the trust to TLS server certificates and asks before it changes anything (`--yes` skips the question), and `stop-server.sh` runs `untrust-ca.sh`, which removes the trust and the certificate from the System keychain and deletes the key. Check with `security find-certificate -c "Caddy Local Authority" /Library/Keychains/System.keychain`, which should find nothing. When you're done, delete `build/e2e`. Without a server, the end-to-end tests skip themselves, so the normal test run above doesn't need one.

To sign in, the UI tests pass app passwords to the app in its launch environment. Only Debug builds read them (`UITestLaunch`) and keep them in memory, so UI tests never read or write the Keychain. Release builds always use the Keychain and the browser sign-in.

The **End-to-end tests** workflow runs on every pull request against the newest Nextcloud that Deck supports, on the minimal server. Every day it also runs both profiles against every Nextcloud major that still gets releases, each with its newest Deck, plus the minimal server without the test app or the Activity app on the newest major, and the UI tests in the double-length pseudo-language (see [CONTRIBUTING.md](CONTRIBUTING.md#the-pseudo-language)), and opens an issue if a run fails. A UI test that fails is run again, up to three times in all, because on GitHub's macOS runners a card's sheet now and then starts opening and never shows (#197); one that only passed on another try shows as a warning on the run. Failed runs, and runs with such a test, upload `nextcloud.log` and the test results, which include a screenshot of the screen whenever a test waited in vain for something to appear. Run it by hand (Actions → End-to-end tests → Run workflow) to pick versions and profiles, or tick **screenshots** to retake the README screenshots from the demo data in light and dark mode. That run opens a pull request with the new screenshots in `docs/screenshots/`.

### Building a signed DMG for distribution

From the repo root:

1. **Generate the app icon** (requires [librsvg](https://wiki.gnome.org/Projects/LibRsvg) for SVG→PNG, or place a 1024×1024 `icon_1024.png` in `Shuffleboard/Assets.xcassets/AppIcon.appiconset/`):

   ```bash
   ./generate-appicon.sh
   ```

2. **Build Release** (sign with your Developer ID before creating the DMG if you want a signed app):

   ```bash
   xcodebuild -project Shuffleboard.xcodeproj -scheme Shuffleboard -configuration Release -derivedDataPath build/DerivedData build
   ```

3. **Create the DMG**:

   ```bash
   APP_PATH=$(find build/DerivedData/Build/Products -name "Shuffleboard.app" -type d | head -n 1)
   ./create-dmg.sh "$APP_PATH" Shuffleboard-1.0.0.dmg "Shuffleboard 1.0.0"
   ```

The icon source is `icon_source.svg`; edit it and re-run `./generate-appicon.sh` to refresh the app icon.

## Releases

Releases are made by [release-please](https://github.com/googleapis/release-please). Merging its release pull request tags the version and creates a GitHub **pre-release**. The **Release Please** workflow then builds the app (signed and notarized), creates a DMG and a ZIP, and attaches them, with the Sparkle `appcast.xml` and `checksums.txt`.

A pre-release reaches nobody automatically. Installed copies check `releases/latest/download/appcast.xml`, and the Homebrew tap follows the latest release; GitHub never counts a pre-release as the latest. To ship one:

1. Download the DMG from the pre-release and test it.
2. Run the **Promote Release** workflow (Actions → Promote Release → Run workflow) with its tag, e.g. `v1.2.3`. It checks that the build attached everything and that the version is newer than the current release, then makes it the full, latest release.
3. Installed copies are offered the update on their next check. The Homebrew tap updates on its next daily run; run **Update Shuffleboard** in [unicornops/homebrew-tap](https://github.com/unicornops/homebrew-tap) to update it straight away.

A pre-release that fails testing stays a pre-release. Fix the problem, and the next release pull request builds a new pre-release.

- **Icon**: The workflow runs `./generate-appicon.sh` (using `librsvg` on the runner) so the built app and DMG use the icon from `icon_source.svg`.
- **Signing and notarization**: The workflow signs and notarizes the app by default. Configure these repository secrets for the release job to succeed: `APPLE_CERTIFICATE_BASE64`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `APPLE_DEVELOPER_ID`, `APPLE_APP_PASSWORD`. Notarization requests are retried, so one dropped request to Apple doesn't fail the release.
- **Keychain**: release builds keep credentials in the data protection keychain, which needs the `keychain-access-groups` entitlement and a Developer ID provisioning profile for `ie.unicornops.shuffleboard` that allows it (repository secret `APPLE_PROVISIONING_PROFILE_BASE64`, the `.provisionprofile` file base64-encoded). The workflow embeds the profile, adds the entitlement only to the release signature, and checks the signed app launches. Debug and CI builds have no profile, so they leave the entitlement out and use the login keychain. The profile has to be regenerated when the Developer ID certificate is renewed.
- **Updates**: the workflow signs the ZIP with the Sparkle EdDSA private key (repository secret `SPARKLE_ED_PRIVATE_KEY`, passed to Sparkle's `sign_update` on stdin) and attaches `appcast.xml` to the release. Installed copies check `releases/latest/download/appcast.xml` (`SUFeedURL` in `Shuffleboard/Info.plist`, next to the public key `SUPublicEDKey`). Losing the private key means existing installs can't be updated automatically, so keep a copy in a secret store.
- **Sparkle version**: Sparkle is the app's only Swift package. `Package.resolved` (in `Shuffleboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`) is committed and pins its revision, and every CI and release build uses it as it is (`-disableAutomaticPackageResolution`), so a build fails rather than pick up anything else. Dependabot opens a pull request for each Sparkle release, updating the project and `Package.resolved`; in the same pull request, set `SPARKLE_VERSION` and `SPARKLE_SHA256` (the checksum of `Sparkle-<version>.tar.xz`) in `release-please.yml`, whose `sign_update` signs the appcast. PR validation (`scripts/check-sparkle-version.sh --online`) fails until all of them agree. Dependabot titles its pull requests `chore(deps)`, which doesn't cut a release; retitle it `fix(deps)` when the update should ship.
- **Rebuilds and dry runs**: run the **Release Please** workflow by hand with a `tag_name` to rebuild that release's assets, or with `dry_run` checked to build, sign and notarize the selected branch without uploading anything.

## API

The app uses only the documented [Nextcloud Deck REST API](https://deck.readthedocs.io/en/latest/API/): v1.0 for boards, lists, cards and labels, and v1.1 for attachments (Deck 1.3 or later):

- `GET /boards` – list boards
- `GET /boards/{id}/stacks` – list stacks (columns) with cards
- Create/update/delete for boards, stacks, and cards
- `PUT /boards/{id}/stacks/{id}/cards/{id}/reorder` – move a card within or between lists
- `/boards/{id}/stacks/{id}/cards/{id}/attachments[/{type}/{id}]` (v1.1) – list, download, upload and delete attachments

Authentication uses Basic auth with the app password obtained through Login Flow v2 (`POST /index.php/login/v2`, then polling). Sign-out revokes it with `DELETE /ocs/v2.php/core/apppassword`.

## Project structure

- **Shuffleboard/** – main app target
  - **Models/** – `Board`, `Stack`, `Card`, `DeckLabel` (Deck API types)
  - **Services/** – `DeckAPI`, `NextcloudAuth`, `KeychainStorage`
  - **Views/** – Login, board list, board detail (columns + cards), card sheet, new stack sheet
  - **Helpers/** – `Color+Hex` for label/board colors
- **ShuffleboardTests/** – unit tests, plus end-to-end API tests (`Server*`) that need a test server
- **ShuffleboardUITests/** – UI tests against a test server
- **scripts/e2e/** – start, seed and stop the end-to-end test server, and run the tests

## License

Shuffleboard is free software, licensed under the [GNU General Public License v3.0](LICENSE). You may use, study, share and modify it; if you distribute it or a modified version, you must do so under the same licence and make the source code available.

Nextcloud is a trademark of Nextcloud GmbH. Shuffleboard is an independent, unofficial client for the Deck app and is not affiliated with or endorsed by Nextcloud.
