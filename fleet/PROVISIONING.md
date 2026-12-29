# Provisioning a new Linux box

Start here to turn a fresh Fedora or Debian VPS into a working machine:
private to the tailnet, with these dotfiles and tools. Follow the steps in
order. Steps 1 to 5 secure the box; don't skip ahead of a check.

This repo is public. Real hostnames, IPs and tailnet names go only in
`fleet/fleet.toml` (git-ignored).

## Before you start

Tell the user what you will do, and get these answers first:

- **Hostname**, and the provider's IP and login user.
- **Trust.** Is this an untrusted machine, such as a rented VPS? If so, tag it
  `tag:isolated` (step 2) and don't copy keys or logins there unless asked.
- **Public ports.** The default is none; everything goes over Tailscale.
- **Way back in.** Confirm that the provider's console opens a login prompt
  and that the user has the root password. Don't lock anything down before
  that.
- **Optional parts** from step 7.

Working rules:

- **Passwords:** never print them. Write one to a `0600` file, pass it with
  `SSH_ASKPASS` and `SSH_ASKPASS_REQUIRE=force`, and delete the file as soon
  as key login works.
- **Remote shell:** it becomes fish. Use `ssh HOST 'bash -s' <<'EOF'`, and give
  commands inside it `</dev/null` (or `ssh -n`), or they swallow the rest of
  the script.
- **Confirmation words:** the scripts below wait for a typed word, so an agent
  can pipe it: `echo APPLY | bash SCRIPT apply`.
- **Keep one session open** while you change SSH or the firewall, and test
  each change from a new connection (`-o ControlPath=none`).

## 1. Inspect and create the user

Read-only first: OS version, users, `/etc/sudoers*`, `sshd -T`, listeners,
firewall, `/etc/apt/sources.list` or dnf repos, running services, cloud-init
config, disk and memory. Unknown root services are often provider agents (see
step 4).

- **Rename the image's default user** (as root):
  `echo RENAME | bash scripts/unstable/rename-user.sh --from OLD --to NEW`.
  Create the user instead if there is only root.
- **Add** the user's public key to `~/.ssh/authorized_keys` and a validated
  passwordless sudoers drop-in.
- **Set the hostname** with `hostnamectl`, and stop cloud-init from resetting
  it: `preserve_hostname: true` in `/etc/cloud/cloud.cfg.d/`.

**Check:** a new login with the key works, and so does `sudo -n true`.

## 2. Join the tailnet

Install Tailscale from its own package repository and `firewalld` from the
distribution's. Then:

```sh
sudo tailscale up --ssh --hostname=NAME --operator="$USER" --accept-risk=lose-ssh
```

Give the user the login URL and wait. Then, in the admin console:

- **Turn off key expiry,** or the box drops off the tailnet when it expires.
- **Untrusted box:** apply `tag:isolated`. The tailnet can reach such a node,
  but it can't open connections to other nodes. That works because the
  policy's grant lists its sources and leaves this tag out. Tagged nodes also
  need their tag in the policy's `ssh` rules. A `check` rule always beats an
  `accept` rule.

**Check:** log in over the tailnet name. For an isolated box, also check that
it can't reach the other machines.

## 3. Lock down SSH and the firewall

Copy the scripts to the box and run them as the new user:

```sh
echo APPLY | bash ssh-server.sh apply --public-key KEY.pub   # keys only, no root
sudo firewall-cmd --permanent --zone=trusted --change-interface=tailscale0
sudo firewall-cmd --reload
bash vps-harden.sh apply --drop-ssh   # asks APPLY, then VERIFY
```

`vps-harden.sh` changes only the running firewall until you type `VERIFY`.
Before that, open a new tailnet login from another machine. To drive it
without a terminal, feed it from a FIFO.

Add `--forwarding` only for a subnet router or exit node.

**Check from another network path:** public port 22 is closed, ping gets no
answer, and password and root logins are refused.

## 4. Remove provider software

**Tencent Cloud** (including resellers of its Lighthouse servers):

```sh
echo APPLY | bash scripts/unstable/tencent-debloat.sh apply
```

It archives what it removes in `/root`. Reboot, then run it with `status`.

**Other providers:** look for the same things by hand.

- Root services, cron jobs, `rc.local` and udev rules.
- cloud-init `vendor_data`, which can put scripts back at every boot.
- Package mirrors, NTP and DNS that only resolve inside the provider's
  network. They break once MagicDNS takes over.

Check again after a reboot, because agents come back. If boot becomes slow,
something is waiting for an address you blocked.

## 5. Dotfiles and tools

`AGENTS.md` says never to run `scripts/install.sh`. The exception is a fresh
box, when the user asked for this setup. It clones this repo, links the
dotfiles, sets fish as the login shell, and installs packages from
`Linuxfile` (Fedora) or `Aptfile` (Debian).

- **Pinned installers:** a "Checksum mismatch" means that the vendor changed
  the script. Read the new version, compare it with the vendor's GitHub copy,
  then update the hash in `install.sh`. Never skip the check.
- **Run it detached** (`nohup … </dev/null >log 2>&1 &`) and follow the log.
- **Skills:** run `scripts/skills-restore.sh` again if the log says bunx was
  not found.
- **Commit signing:** without the signing key, turn off `commit.gpgsign`,
  `tag.gpgsign` and `tag.forceSignAnnotated` in `~/.gitconfig-private`.

**Docker** (in the `Aptfile` and `Linuxfile`): `packages.sh` binds published
ports to localhost and makes firewalld block public ones, but only if firewalld
is already installed. On Fedora it does this only before Docker's first install.
Docker turns IP forwarding on. Run `tencent-debloat.sh apply` again afterwards,
so that its rules cover containers.

**Check:** `lnk pull` and `lnk pull -H linux` report nothing to do, `git
status` is clean, and `agent-browser doctor` passes. Then test `docker run -p
0.0.0.0:8082:80 …` and confirm that the port is closed from outside.

## 6. Reach it with Rex

Install Rex from its [package repository][rex], then run `rex server install`
as the user. Connect with `ssh://USER@NAME.TAILNET`.

- **Don't use `--tailscale`.** It adds a second tailnet node with its own
  access, which bypasses `tag:isolated`.
- **Keep Remote Control off** in every Rex app that connects to an untrusted
  box. The app offers its actions to every server it connects to.

[rex]: https://www.superlogical.com/rex/docs/linux/installation

## 7. Optional parts

- **Claude Code:** `curl -fsSL https://claude.ai/install.sh | bash`, then the
  user runs `claude` to sign in. The optional `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB`
  sandbox needs `bubblewrap` and `socat` (in the manifests) and a readable
  `/run/containerd`; `packages.sh` writes `/etc/tmpfiles.d/99-claude-bwrap.conf`
  for that.
- **pnpm and yarn:** `corepack enable pnpm yarn`, then `corepack prepare
  --activate` for each.
- **Desktop automation:** `bash scripts/unstable/headless-x11.sh register`
  gives `agent-desktop` a virtual display; add `--desktop xfce` for a desktop
  people can use. `vnc-on` (password on stdin) also
  shares it on port 5900 of the tailnet name, with nothing open publicly.
- **T3 Code:** install the same version as the other machines
  (`T3CODE_VERSION=… sh install.sh` from `https://t3.codes/install.sh`).
  - Run `t3 service install`, `tailscale serve --bg 3773` and `t3 service
    protect`. Avoid `t3 up --yes`, which turns on the public relay.
  - The user pairs devices with `t3 pair --tailscale`.
  - To copy settings, stop `t3code.service`, merge
    `~/.t3/userdata/settings.json`, and start it again. Provider keys are in
    `~/.config/*/api-key` and `secrets/text-generator-*`. Never copy
    `peer-link-*` or `cloud-*` secrets.
- **CLIs that need a keyring** (`acli`): see below.

### Keyring and browser logins without a desktop

`acli` fails at once if nothing provides `org.freedesktop.secrets`. Install
`gnome-keyring`, disable its own user units, and enable this one as
`~/.config/systemd/user/headless-keyring.service`. The keyring has a blank
password, so anyone who can read the user's files can read the logins.

```ini
[Unit]
Description=Secret Service keyring without a desktop (blank password)
After=dbus.socket

[Service]
ExecStart=/bin/sh -c 'echo | exec gnome-keyring-daemon --foreground --unlock --components=secrets'
Restart=on-failure

[Install]
WantedBy=default.target
```

For the browser step:

1. Put a fake `xdg-open` first on `PATH` that writes its argument to a private
   file.
2. Start the login, and read the URL from that file.
3. Forward the callback port in that URL from the user's machine with
   `ssh -L`.
4. The user opens the URL on that machine.

## 8. Finish

1. **Reboot**, after checking that no Rex sessions or T3 threads are running.
2. **Repeat the checks:** tailnet login, closed public ports, isolation,
   `systemctl --failed`, `systemctl --user --failed`, and every service you
   added.
3. **Add the box to `fleet/fleet.toml`:** OS, tailnet name, quirks, where the
   backups are, and which keys and logins to revoke if the box is given up.
   Add it to `main` only if it should get fleet-wide syncs.
4. **Tell the user** what you changed, what you didn't test, and what they
   still have to sign in to.

## Scripts

| Script | Use |
|---|---|
| `scripts/unstable/rename-user.sh` | rename the image's default user |
| `scripts/unstable/tailscale-ssh.sh` | turn on Tailscale SSH on a box that has already joined |
| `scripts/unstable/ssh-server.sh` | key-only sshd, with rollback; `--tailnet-password` still takes passwords from the tailnet |
| `scripts/unstable/vps-harden.sh` | close the public firewall, with rollback |
| `scripts/unstable/tencent-debloat.sh` | remove and block Tencent agents |
| `scripts/install.sh` | first-time setup: dotfiles, toolchains, packages |
| `scripts/packages.sh` | install from `Linuxfile` or `Aptfile` |
| `scripts/globals.sh` | npm, bun, Go, Composer and uv tools |
| `scripts/skills-restore.sh` | restore agent skills from the lock file |
| `scripts/unstable/headless-x11.sh` | virtual display |

When a step here turns out wrong or incomplete, fix this file in the same
change.
