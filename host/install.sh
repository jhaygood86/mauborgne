#!/bin/sh
# Lets the Generic Flatpak's password and passkey API confirm each request with you.
# A Flatpak cannot install a polkit policy itself. Run as: sudo sh host/install.sh
set -eu
install -Dm644 "$(dirname "$0")/io.github.jhaygood86.mauborgne.policy" \
    /usr/share/polkit-1/actions/io.github.jhaygood86.mauborgne.policy
