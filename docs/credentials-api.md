# Mauborgne's passwords and passkeys API

Other apps can look up and save passwords, and use and create passkeys, over D-Bus. **Passkey private keys are never
handed out**: Mauborgne does the signing. The interface is in
[`data/io.github.jhaygood86.mauborgne.Credentials1.xml`](../data/io.github.jhaygood86.mauborgne.Credentials1.xml).

| | |
|---|---|
| Bus | session, D-Bus activatable (no window needed) |
| Name | `io.github.jhaygood86.mauborgne.Credentials` |
| Path | `/io/github/jhaygood86/mauborgne/Credentials` |
| Interface | `io.github.jhaygood86.mauborgne.Credentials1` |

A Flatpak client needs `--talk-name=io.github.jhaygood86.mauborgne.Credentials`.

```bash
gdbus call --session --dest io.github.jhaygood86.mauborgne.Credentials \
  --object-path /io/github/jhaygood86/mauborgne/Credentials \
  --method io.github.jhaygood86.mauborgne.Credentials1.Lookup example.com --timeout 120
```

Every call can bring up a dialog, so use a long timeout.

## Methods

| Method | Does |
|---|---|
| `Lookup (site)` | logins `(id, site, username, password)` saved for a site or one of its parent domains |
| `ListAll ()` | every login |
| `Save (site, username, password)` | saves a login; changing a password is always asked about, and the old one is kept |
| `RequestAccess (rights)` | Orbylis only: asks to stop being asked, for `passwords-read`, `passwords-save`, `passkeys` |
| `ListPasskeys (origin)` | `(credential id, rp id, username)` |
| `GetAssertion (origin, request_json, client_data_hash)` | signs a WebAuthn `get()` request; the answer is a `PublicKeyCredential` as JSON |
| `CreateCredential (origin, request_json, client_data_hash)` | creates an ES256 passkey for a WebAuthn `create()` request |
| `GetCloudBackupStatus ()` | `on` (sync is on here; it may still be paused), `off` or `unavailable`; never shows a dialog |
| `SetUpCloudBackup ()` | for an app whose user already chose it: takes them through account, subscription and cloud password, turns sync on and returns the status once that is done or they cancel |

`client_data_hash` is empty unless you build the client data yourself (32 bytes then). `origin` must be `https` (or
localhost), and the site's `rpId` must be it or a parent domain of it.

On a computer where Cloud Backup was never set up, a lookup that finds nothing, a save, and `RequestAccess` also
ask the person once whether to set it up. "Not Now" is remembered. The reply waits while they do it, so give calls a
long timeout. Where sync is on, Mauborgne refreshes before answering and uploads after saving, with or without its
window.

An app that calls `GetCloudBackupStatus` or `SetUpCloudBackup` offers Cloud Backup itself: Mauborgne no longer offers
it on that app's requests. Call them before `RequestAccess`.

The `Changed (ids)` signal is sent only to connections that were given logins. It names items, never their contents.

## Errors

All are `io.github.jhaygood86.mauborgne.Credentials1.Error.*`: `Denied`, `Unavailable` (see below), `Invalid`,
`NotFound`, `Busy` (one dialog at a time; a few requests a minute; a pause after repeated refusals) and
`NotSupported`, and `Exists` (a passkey named in `excludeCredentials` is already saved). `Locked`: the saved data is locked
(Orbylis) and was not unlocked; it never means that nothing is saved.

## Who may use it

**Generic build.** Apps cannot be told apart, so every request shows a dialog and then asks polkit to check it is you.
Nothing is remembered. A Flatpak cannot install a polkit policy, so install it once:

```bash
sudo sh host/install.sh
```

Until then every call answers `Unavailable`. Remove it with
`sudo rm /usr/share/polkit-1/actions/io.github.jhaygood86.mauborgne.policy`.

**Orbylis build.** `orbylis-app-services` says which installed Flatpak, or which program of the system image, is asking;
programs from anywhere else are refused. A person can choose "Always Allow", which is listed and removable under
Connected Apps. Using a passkey, and keeping a permission, always asks for your password or PIN. This needs the
"Identify other apps" and "Ask you to confirm it's you" capabilities to be allowed for Mauborgne.

The computer's passkey service (`/usr/libexec/orbylis-passkeys`) asks on behalf of whichever website a browser is
showing, so nothing is kept for it: `RequestAccess` answers `NotSupported`, every sign-in and new passkey is asked about,
and `ListPasskeys` asks nothing, as it only fills that service's chooser.
