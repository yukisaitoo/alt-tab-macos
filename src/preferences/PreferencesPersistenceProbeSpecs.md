# PreferencesPersistenceProbe — Specs

At launch AltTab warns when macOS isn't persisting its preferences to disk (#5790). `PreferencesPersistenceCheck`
gathers the filesystem state of each suite's backing plist (`SuiteFacts`); `PreferencesPersistenceProbe` turns it
into a `Verdict`: `.ok`, or `.broken` naming the offending paths.

- **A filesystem check, not a write-and-read-back canary.** cfprefsd caches in memory and defers the disk flush,
  so an in-process read-back looks fine even when nothing reaches disk; `CFPreferencesAppSynchronize`'s success
  return is documented-unreliable; and a cross-launch canary can't tell a first launch from a broken store.
- **Two definitive break conditions:** the plist is a symlink (dotfile-sync tools such as Mackup; cfprefsd won't
  persist through it), or it exists and isn't writable by us (a `root`-owned plist after a `sudo` launch).
- **Fail-safe.** Nothing else is flagged: an absent plist (a fresh install, or before cfprefsd first writes), a
  writable regular file, or a stat failure is `.ok`. A false positive is a maddening dialog on a healthy machine.
- **Absent is never broken**, whatever `isWritable` the shell passed. This keeps first-launch users quiet.
- **Symlink wins over writability.** A symlinked plist is reported as symlinked only: the link's own permissions
  are irrelevant, and its fix (stop syncing it) differs from the ownership fix.
- **Reported separately.** `.broken` carries a symlinked list and an unwritable list, so the dialog gives the
  matching advice; at least one is non-empty. The only suite in scope today is `standard`.
- **No "don't show again".** The check runs on every launch, and a suppression flag couldn't persist anyway.
