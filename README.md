<p align="center">
  <img src="docs/images/wordmark.svg" alt="Mauborgne" width="360">
</p>

<p align="center">
  <b>For Linux Desktops</b><br>
  The free and open source Linux desktop client: TOTP and HOTP codes for GNOME, kept in your keyring,
  with optional encrypted Cloud Backup. (Mauborgne for Windows and Android are separate apps.)
</p>

<p align="center">
  <img src="docs/images/screenshot.png" alt="Mauborgne showing a one time code" width="720">
</p>

## Features

* **TOTP and HOTP codes** with SHA-1, SHA-256 and SHA-512, shown large with a countdown, one click to copy
* **Secrets in your keyring**: passcode secrets are stored with libsecret (the Flatpak secrets portal in the sandbox), never in plain files
* **Add passcodes** from a QR code image, a setup key, or an Aegis vault
* **Passkeys and passwords**: see and search what you have saved; add, edit and import passwords (Chrome, Firefox or Bitwarden CSV). Showing or copying a password asks for your own password first
* **Export** a passcode as a QR code, or any or all passcodes as an encrypted Aegis vault
* **Cloud Backup** (optional, $10 per year; the app itself is free): end to end encrypted backup and automatic sync with the Mauborgne apps for Windows and Android. Your cloud password never leaves your device
* **Sandboxed**: runs as a Flatpak with only the access it needs

## Installing

On [Oculus Desktop](https://oculusdesktop.com), get the Oculus edition from the Oculus Apps source:

[![Install now on Oculus Desktop](docs/images/install-on-oculus-dark.svg)](https://oculusdesktop.com/get/io.github.jhaygood86.mauborgne/)

Everywhere else, install the Generic edition from Mauborgne's Flatpak repository.

Mauborgne is distributed as a Flatpak from its own repository: the application is stored as OCI images in
the GitHub Container Registry and a small index is served from GitHub Pages (published with
[AetherPak](https://github.com/aetherpak/actions)). Add the remote once, then install:

```bash
flatpak remote-add --user \
  --signature-lookaside=https://linux.mauborgne.app/sigs \
  mauborgne https://linux.mauborgne.app/mauborgne.flatpakrepo
flatpak install --user mauborgne io.github.jhaygood86.mauborgne
```

The images are signed (Flatpak 1.17 or newer verifies them). The signing key is `Mauborgne Releases <jhaygood86@gmail.com>`, fingerprint `F6B4 229E 4C6C 38FE B2D4  78E3 316E 5078 B7B3 5D08`. With an older Flatpak, add the remote without verification instead:

```bash
flatpak remote-add --if-not-exists --user --no-gpg-verify mauborgne oci+https://linux.mauborgne.app
```

`stable` follows the tagged releases and `beta` follows `main`; choose a channel with
`io.github.jhaygood86.mauborgne//beta`. The GNOME runtime is pulled from Flathub, so that remote needs to be
configured too.

## Building and Installation

There are two builds of the app from the same source:

| Build | Looks like | Built on | Manifest |
|---|---|---|---|
| Generic | libadwaita | GNOME 51 | `io.github.jhaygood86.mauborgne.yml` |
| Orbylis | Granite and Marble | Orbylis SDK 27.0 (Orbylis Desktop) | `io.github.jhaygood86.mauborgne.orbylis.yml` |

```bash
flatpak run org.flatpak.Builder --user --install-deps-from=flathub --install --force-clean build-generic io.github.jhaygood86.mauborgne.yml
```

```bash
flatpak run org.flatpak.Builder --user --install --force-clean build-orbylis io.github.jhaygood86.mauborgne.orbylis.yml
```

Without Flatpak, run `meson setup build` (add `-Dplatform=orbylis` for the Orbylis build) and `meson compile -C build`.
The Generic build needs gtk4, libadwaita-1 >= 1.8, libportal-gtk4, libsoup-3.0, webkitgtk-6.0, cotp, libsecret-1,
gee-0.8, json-glib-1.0, libgcrypt and, optionally, cargo (without it Cloud Backup is unavailable). The Orbylis build
needs granite-9 and marble-9 instead of libadwaita.

## Tests

The tests use a private D-Bus session with a mock keyring and draw on a private Broadway display, so they never
touch your keyring or open windows. Build the dependencies once, then run them in the SDK; the number is the line
coverage below which the run fails.

```bash
flatpak run org.flatpak.Builder --user --force-clean --stop-at=mauborgne build-dev io.github.jhaygood86.mauborgne.yml
```

The OPAQUE client is built offline, so fetch its crates once:

```bash
flatpak build --share=network --filesystem="$PWD" --env=CARGO_HOME="$PWD/_build/cargo" --env=PATH=/usr/bin:/usr/lib/sdk/rust-stable/bin build-dev cargo fetch --locked --manifest-path subprojects/opaque-bridge/Cargo.toml
```

```bash
build-aux/in-sdk.sh build-aux/test.sh _build/generic 80
```

For the Orbylis build (its test manifest adds `dbus-daemon`, which the Orbylis SDK does not ship):

```bash
flatpak run org.flatpak.Builder --user --force-clean --stop-at=mauborgne build-orbylis-dev io.github.jhaygood86.mauborgne.orbylis.test.yml
```

```bash
BUILD_DIR=build-orbylis-dev build-aux/in-sdk.sh build-aux/test.sh _build/orbylis 80 -Dplatform=orbylis
```

## Passwords and passkeys for other apps

Other apps can look up and save passwords, and sign in with passkeys, over D-Bus, with your permission for each. Passkey
private keys are never handed out. See [docs/credentials-api.md](docs/credentials-api.md).

* **Generic**: for Flatpak apps. Apps cannot be identified, so every request is confirmed with your password. This needs
  one file on the host, which a Flatpak cannot install itself: `sh host/install.sh`. Without it the API refuses
  requests and the rest of the app works as usual.
* **Orbylis**: for Flatpak apps and programs that came with the system. Allow Mauborgne to identify other apps and to
  confirm it is you (on its page in Software); apps can then be always allowed, and removed again under Connected Apps.
  These permissions are honoured only for the copy installed from the Orbylis Apps source.

## Cloud Backup sign-in on Orbylis

The Orbylis edition gets its Cloud Backup license through the Orbylis Desktop account in Online Accounts. The first time,
Online Accounts asks whether to allow Mauborgne. Without an account it offers to add one, or to sign in on the Customer
Portal as the Generic edition does.

## Translations

Translations use Weblate. Contribute at https://hosted.weblate.org/projects/maurbogne/

## Special Thanks

Mauborgne utilizes the following open source software that we would like to thank!

 * **[libcotp](https://github.com/paolostivanin/libcotp)** We utilize libcotp for generating the OTP tokens
 * **[quirc](https://github.com/dlbeer/quirc/)** We utilize quirc for parsing QR Codes
 * **[QR Code generator](https://github.com/nayuki/QR-Code-generator)** We utilize Nayuki's library for creating QR Codes
 * **[opaque-ke](https://github.com/facebook/opaque-ke)** The OPAQUE protocol implementation behind Cloud Backup's password handling
 * **[GNOME](https://www.gnome.org)** We are built on the GNOME platform: GLib, GTK 4, libadwaita and WebKitGTK
 * **[flatpak](https://www.flatpak.org)** The future of app distribution. We also utilize their libportal for desktop portals

## License

Mauborgne is licensed under the GNU General Public License, version 3 or later (see `LICENSE`).

The one exception is `subprojects/opaque-bridge`, the OPAQUE client used by Cloud Backup, which is dual licensed
under `GPL-3.0-or-later` or a commercial license (see `subprojects/opaque-bridge/LICENSE.md`).
