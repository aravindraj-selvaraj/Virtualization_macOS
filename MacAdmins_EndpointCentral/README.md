# Mac Admins India × ManageEngine Endpoint Central Workshop — VM Setup

Bengaluru · Saturday, 12 December 2026 · Aloft Bengaluru Outer Ring Road

Build a clean macOS virtual machine on your own Mac **before the workshop** so you can enroll it in ManageEngine Endpoint Central during the hands-on session. These templates create a plain VM with a local admin account. They include **no MDM profile or enrollment**; you'll do that in the workshop.

> **Apple Silicon only.** This workshop setup works only on Apple Silicon Macs (M1 or later). Intel Macs are not supported.

## Pick your VM

| Template | VM you get | Host Mac must be on | Default VM name |
|---|---|---|---|
| `manageengine_macos26.6.2_tahoe-tart.pkr.hcl` | macOS Tahoe **26.6.2** | **macOS 26.6.2 or later** | `tahoe-workshop-266` |

> **Note: macOS 27 (Golden Gate) is not included.** macOS 27 currently has MDM enrollment issues, which are reported to be fixed in macOS 27.3 beta. Until then, please use the Tahoe 26.6.2 VM for the workshop.

## ⚠️ Your Mac's OS must be the same or newer than the VM

A Mac cannot create a VM that runs a newer macOS than its own. Check your version first (Apple menu → About This Mac, or run `sw_vers -productVersion`).

| Your Mac runs | Can build Tahoe 26.6.2 VM? |
|---|---|
| macOS 26.2 | ❌ No. Update to 26.6.2 or later |
| macOS 26.6.2 or later | ✅ Yes |

If you're below the required version, update first: **System Settings → General → Software Update**. Do this at home rather than at the venue, as updates are large.

`./build.sh` runs this check for you (it uses `check-host.sh`), so you don't need to do it by hand.

## Requirements

- **Apple Silicon Mac** (M1 or later). Intel Macs are not supported.
- Host macOS version as in the tables above.
- **At least 16 GB RAM** (the VM uses 8 GB) and **60 GB or more free disk space**. The IPSW download is about 17 GB, and the VM disk is thin-provisioned (it grows as used, up to 100 GB).
- Good internet. Run the build **at home**, not on venue Wi-Fi.

[Homebrew](https://brew.sh), `tart` and `packer` are **installed for you** by the build script if they are missing.

## Steps

### 1. Get these files

```bash
git clone https://github.com/karthikeyan-mac/Virtualization_macOS.git
cd Virtualization_macOS/MacAdmins_EndpointCentral
```

### 2. Build everything with one command

```bash
./build.sh
```

That is all you run. The script does each of these in order, and skips any step that is already done, so **if anything fails or you stop it, just run `./build.sh` again** and it carries on:

1. Checks your Mac (Apple silicon, macOS new enough).
2. Installs Homebrew, `tart` and `packer` if they are missing (Homebrew may ask for your Mac password).
3. Installs macOS once into a pristine base VM, `tahoe-base-266`. This is the slow, download-heavy part, and it never repeats.
4. Builds the template VM `tahoe-workshop-266`: types through Setup Assistant, creates the `admin` account and applies the settings.
5. Clones the template into your working VM, **`workshop-vm`**, with a random serial number and MAC address (needed for MDM enrollment).

The whole thing takes **30–60 minutes** the first time. On Tahoe the build types into Setup Assistant for you. The VM runs headless (no VM window opens), so you **can keep using your Mac and other apps normally** while it runs, and the script keeps your Mac awake for you. Just keep these in mind:

- Keep the Mac **plugged in and the lid open**. If the Mac sleeps, the VM pauses and the automation breaks. A closed MacBook lid sleeps the Mac even though the script keeps it awake.
- Don't stop the build (Ctrl-C) or quit Terminal while it runs.
- Don't start the VM yourself with `tart run` while the build is in progress.

Other things the script can do:

| Command | What it does |
|---|---|
| `./build.sh --run` | Does everything, then starts `workshop-vm` |
| `./build.sh base` | Only creates the base VM |
| `./build.sh rebuild` | Deletes the template and workshop VMs (it asks first) and builds them again, reusing the base |
| `./build.sh reinstall` | Also deletes the base and reinstalls macOS from the IPSW (it asks first) |
| `./build.sh -y ...` | Skips the confirmation question |
| `./build.sh --help` | Shows all options |

### 3. Start the VM

```bash
tart run workshop-vm
```

Log in (auto-login is on) with:

- **Username:** `admin`
- **Password:** `admin`

To share your home folder with the VM (it appears inside at `/Volumes/My Shared Files/SharedFolder`):

```bash
tart run workshop-vm --dir=SharedFolder:~
```

### 4. Bring it to the workshop

Bring your Mac **charged**, with the VM built and tested. Enrollment in ManageEngine Endpoint Central will be covered during the hands-on session.

## Your VMs

| VM | What it is |
|---|---|
| `workshop-vm` | **Use this one.** Your working copy. |
| `tahoe-workshop-266` | The clean template. Don't run it, so you can always re-clone from it. |
| `tahoe-base-266` | The pristine macOS install used to rebuild the template (about 25 GB). Safe to delete once your VM works: `tart delete tahoe-base-266`. |

If `workshop-vm` gets messy, start over from the template in seconds, with no rebuild:

```bash
tart delete workshop-vm && ./build.sh
```

For more options, see the [main README](../README.md).

## Troubleshooting

| Problem | Fix |
|---|---|
| The script prints `FAIL` at the host check | Your Mac's macOS is older than the VM. Update it. |
| Build fails or hangs partway | Run `./build.sh` again. The base VM is reused, so macOS is not reinstalled. If it says a VM already exists from the failed run, delete it with `tart delete tahoe-workshop-266` first. |
| Build sits at `Typing commands with key interval 100ms...` or Setup Assistant ends up on the wrong screen | Fixed in the current template. The Setup Assistant language list is ordered by your Mac's region (e.g. "English (India)" and "English (UK)" come first on some Macs), which used to select the wrong language and derail the typed steps. Pull the latest version of this folder, delete the half-built VM (`tart delete tahoe-workshop-266`) and run `./build.sh` again. |
| Out of disk space | Free up 60 GB or more, then retry. Delete failed VMs with `tart delete`. |

Need help? Ask in the Mac Admins India community channel before the event.
