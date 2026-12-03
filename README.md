# Kharcha Book

Personal expense tracker in rupees. An installable web app (PWA): open the site in Chrome on Android and tap **Install app**.

- All data stays on the phone (browser storage), unless you turn on **Cloud sync**.
- **Cloud sync** (optional, More → Google account & backup): keeps your entries in the app's Supabase database, linked to your Google email, and syncs them both ways, so an entry added on another phone (or added for you by your assistant) shows up on its own. The database schema is in `supabase/migrations/`.
- **Sign in with Google** (More → Google account & backup). Your Google account is your identity; after every change your data is backed up on its own to a private app folder in *your own* Google Drive (`drive.appdata`, hidden from My Drive). On a new phone, sign in with the same account and the app offers to bring your old data back.
- Signing in asks only for your name, email and that private app folder. A visible copy in My Drive and adding spends from Gmail are separate, optional permissions.
- **More → Full backup** still saves a backup file you can keep anywhere, and **More → Import or restore** brings one back.
- Works offline after the first visit.
- Imports the Excel export of the old "My Expenses" app.

No personal data is stored in this repository.
