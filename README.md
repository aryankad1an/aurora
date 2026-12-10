<p align="center">
  <img src="docs/logo.png" alt="Aurora" width="96">
</p>

<h1 align="center">Aurora</h1>

<p align="center">
  An iPhone app for emailing recruiters through your own Gmail account.
</p>

<p align="center">
  <img src="docs/screenshots/home.png" alt="Companies" width="220">
  <img src="docs/screenshots/compose.png" alt="Compose" width="220">
  <img src="docs/screenshots/activity.png" alt="Sent mail" width="220">
</p>

Aurora keeps a list of companies and the people who hire there. You write a
template once, pick who should get it, and Aurora sends each person their own
copy. It then watches your inbox for replies and bounces.

- **Compose.** Placeholders fill in each person's name and company. You can read and edit every mail before it goes.
- **Queue.** Send now or schedule for later. Pause, resume and retry at any point.
- **Track.** Replies and bounced addresses are matched to the mail you sent.
- **Write.** Draft or edit text with Apple Intelligence, and review the changes before keeping them.
- **Share.** Contacts are end-to-end encrypted. Give someone your code and private key to share yours.

There are more pictures in [SCREENSHOTS.md](SCREENSHOTS.md).

## Contents

- [Setup](#setup)
- [How it works](#how-it-works)
- [Code layout](#code-layout)
- [Tests](#tests)
- [Scripts](#scripts)
- [Known limits](#known-limits)

## Setup

You need Xcode with the iOS 27 SDK, a [Supabase](https://supabase.com) project
and a [Google Cloud](https://console.cloud.google.com) project. There are no
package dependencies.

### 1. Google

1. Enable the Gmail API.
2. Set up the OAuth consent screen with the scopes `gmail.send` and
   `gmail.readonly`. Leave it in Testing and add your Gmail address as a test user.
3. Create an OAuth client ID of type **iOS**, using your bundle ID.

### 2. Supabase

1. Run [`scripts/schema.sql`](scripts/schema.sql) in the SQL editor, then
   [`scripts/rls_migration.sql`](scripts/rls_migration.sql). The second one is
   what stops accounts from touching each other's data, so don't skip it.
2. Under **Authentication → Sign In / Providers → Google**, turn Google on and
   add your iOS client ID to **Client IDs**. No secret is needed.

### 3. Xcode

1. Fill in [`Aurora/AppConfig.swift`](Aurora/AppConfig.swift):

   | Setting | Value |
   |---|---|
   | `supabaseURL` | Your project's URL |
   | `supabaseAnonKey` | Its publishable key |
   | `googleClientID` | The iOS client ID |
   | `googleRedirectScheme` | The client ID reversed: `com.googleusercontent.apps.…` |

2. If you aren't using the original Apple developer team, replace
   `com.realaryan.JTracker` with your own bundle ID across the project. It also
   appears in `Info.plist`, the App Group and the entitlements. (JTracker is
   the app's old name.)
3. Run the `Aurora` scheme.

On first launch you sign in with Google, then pick a code and a private key for
your contacts. Writing help also needs a shortcut, which takes a minute to make:
the steps are in **Settings → Writing Shortcut**.

## How it works

Aurora is a SwiftUI app with no server of its own. It talks to Supabase for
data and to the Gmail API for mail.

### Sending

`MailQueue` saves each batch to disk with a copy of its templates, so editing a
template doesn't change mail that's already queued. Mails go out one at a time,
a little over a second apart.

The queue must never mail someone twice. If the connection drops during a send,
there's no way to know whether Gmail took the mail, so the queue searches the
Sent folder before trying again. If it can't tell, it marks the mail as failed.

### Replies and bounces

`ReplySync` searches Gmail for mail that arrived since its last check, then reads
the threads that changed. It goes by thread rather than sender, because replies
often come from a colleague or a hiring system. `BounceParsing` reads delivery
failure notices and works out which address failed and why.

Checks run when the app opens and, when iOS allows it, in the background.

### Names

`{Receiver-Name}` is only filled in when Aurora is sure of the name: from the
contact, from a signed reply, or from an address like `first.last@`. Otherwise
the greeting is left out. See `RecipientName` and `MailboxNames`.

### Writing help

Requests go to a shortcut called Aurora Writer, which runs Apple's cloud model
and sends the answer back through the `aurora://` URL scheme. `WritingAssistant`
rejects an answer that drops a placeholder.

### Encryption

Contacts, sent mail, templates and profiles are sealed on the phone with AES-GCM
before they're uploaded.

- Each person's contacts live in a **vault** with a public code and a private
  key. Sharing means giving someone both.
- Everything else is sealed under an **account key**, kept in iCloud Keychain. A
  recovery phrase, shown once, is the backup.

The server can still read company names, which company a contact belongs to,
whether an address works, and when mail was sent or answered. Row-level security
limits each account to changing its own rows; the company list is shared.

## Code layout

```
Aurora/
  Models/      Stores, networking, the mail queue, reply checks, encryption
  Views/       Screens and shared components
  Support/     Theme, motion, keychain, file storage
AuroraLive/    Widgets and Live Activities
Shared/        Code used by both the app and the widgets
Tests/         Test programs
scripts/       Database setup and data tools
```

`RootView` creates the stores and passes them down through the environment.
`MailQueue` and `ReplySync` take closures for anything that reaches Gmail or
Supabase, which is how the tests run them against a fake mailbox.

Good places to start reading:

| To change | Look at |
|---|---|
| How mail is sent | `Models/MailQueue.swift` |
| How replies are found | `Models/ReplySync.swift` |
| How bounces are read | `Models/BounceParsing.swift` |
| Database calls | `Models/SupabaseAPI.swift` |
| Encryption | `Models/Sealing.swift`, `Models/VaultStore.swift` |
| Lists, rows and colours | `Views/PlainList.swift`, `Support/DesignSystem.swift`, `Shared/Palette.swift` |

## Tests

```bash
Tests/run.sh
```

The tests are plain Swift programs that run on a Mac without a simulator. None
of them send mail or touch the network.

The database rules have their own test, which starts a temporary Postgres server
(`brew install postgresql@14`):

```bash
python3 scripts/rls_test/test_rls.py
```

## Scripts

| Path | What it's for |
|---|---|
| `schema.sql`, `rls_migration.sql` | Setting up a new database |
| `rls_rollback.sql`, other `.sql` files | Undoing the access rules, and upgrading an older database |
| [`company_verification/`](scripts/company_verification/README.md) | Cleaning up companies and names, importing contacts |
| [`fresher_ledger/`](scripts/fresher_ledger/README.md) | Importing companies that hire new graduates |
| `app_icons/` | Drawing the app icon |

The Python scripts need `SUPABASE_SERVICE_KEY` set to the project's secret key.
That key bypasses every access rule, so keep it out of the repository.

## Known limits

- **Sign-in expires weekly.** Google ends sessions after seven days while the
  OAuth app is in Testing. Publishing it requires Google's review, because
  `gmail.readonly` is a restricted scope.
- **Scheduled mail needs a tap.** iOS won't run an app at a set time, so Aurora
  sends a notification and waits for you.
- **Background work needs a real iPhone.** The simulator doesn't run it.
- **Gmail caps daily sending.** A personal account can send a few hundred mails
  a day. The queue pauses when it reaches the cap.
