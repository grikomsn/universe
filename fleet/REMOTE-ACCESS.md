# Remote access

How to reach the Mac and the Fedora desktop from a phone or another machine,
and how to rebuild or undo the setup. Headless boxes are covered at the end.

This repo is public: keep hostnames, IPs and passwords out of this file.
`fleet/fleet.toml` has the names.

| | Home network | Tailscale |
|---|---|---|
| VNC (5900), both | blocked | works |
| SSH (22), Mac | key only | key or password |
| SSH (22), Fedora | key only | Tailscale SSH, may ask for a browser check |
| RDP (3389, 3390), Fedora | off | off |

SSH by key stays open on the home network on purpose: it is the way back in
when Tailscale is down.

## Never port-probe Fedora's VNC

`nc -z`, a port scan, or anything else that opens 5900 and closes it right
away crashes gnome-remote-desktop 50.2 and drops live sessions. It restarts by
itself. Check from the machine instead:

```sh
ss -ltn | grep 5900
systemctl --user status gnome-remote-desktop
```

## Mac

1. Turn on Screen Sharing and Remote Login in System Settings > General >
   Sharing. VNC signs in with the Mac account.
2. Limit VNC to the tailnet. The rules load again at every boot.

   ```sh
   bash scripts/unstable/vnc-tailscale-only.sh register
   ```

3. Require a key for SSH, except from the tailnet:

   ```sh
   bash scripts/unstable/ssh-server.sh apply --tailnet-password
   ```

`sudo` asks for Touch ID on the Mac's own screen first, so a remote or agent
run hangs until someone answers there. Put admin steps in one run.

## Fedora (GNOME)

1. Turn on VNC with a password. The commands are in
   `vnc-tailscale-only.sh --help`; GNOME uses at most 8 characters.
2. Limit VNC to the tailnet, and require a key for SSH:

   ```sh
   bash scripts/unstable/vnc-tailscale-only.sh register
   bash scripts/unstable/ssh-server.sh apply
   ```

3. Allow connections while the screen is locked, which GNOME refuses by
   default. Install
   [Allow Locked Remote Desktop](https://extensions.gnome.org/extension/4338/),
   then log out and back in at the machine:

   ```sh
   gnome-extensions install FILE.zip
   gnome-extensions enable allowlockedremotedesktop@kamens.us
   gnome-extensions info allowlockedremotedesktop@kamens.us   # State: ACTIVE
   ```

4. Turn off RDP:

   ```sh
   grdctl rdp disable                 # desktop sharing, 3390
   sudo grdctl --system rdp disable   # remote login, 3389
   ```

VNC needs a logged-in session, so it doesn't work at the login screen. Avoid
rebooting remotely: the encrypted disk may wait for its passphrase.

Not confirmed yet: connecting over VNC while Fedora is locked. The extension
is active, but nobody has recorded a successful login that way.

## When it breaks

- **Fedora refuses VNC while locked:** over SSH, find the session on `seat0`
  with `loginctl`, then run `loginctl unlock-session ID`. This leaves the
  screen unlocked.
- **Tailscale is down:** use SSH with a key on the home network.
- **After an OS upgrade or reboot:** run both scripts with `status`, and check
  that the GNOME extension is still active.

## Undo

```sh
bash scripts/unstable/vnc-tailscale-only.sh deregister   # VNC open to every network again
bash scripts/unstable/ssh-server.sh rollback
grdctl rdp enable                                        # Fedora
sudo grdctl --system rdp enable                          # Fedora
```

`vnc-tailscale-only.sh register --ssh` closes SSH to the home network too.
That removes the fallback above.

## Headless Linux boxes

`scripts/unstable/headless-x11.sh vnc-on` shares a virtual display through
Tailscale Serve, with nothing open publicly. See "Optional parts" in
`fleet/PROVISIONING.md`.
