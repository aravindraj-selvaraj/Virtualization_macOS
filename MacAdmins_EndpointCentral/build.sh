#!/bin/bash
# One command to get a workshop VM: ./build.sh
#
# It is safe to re-run. Every step is skipped if it is already done, so after a failure or an
# interruption you just run it again and it carries on:
#
#   1. Checks the host (Apple silicon, macOS new enough)
#   2. Installs Homebrew, tart and packer if they are missing
#   3. Installs macOS once into a pristine base VM        tahoe-base-266   (slow, one time)
#   4. Builds the template VM from it: Setup Assistant    tahoe-workshop-266
#      automation + account + settings (clone of the base, so macOS is not reinstalled on retries)
#   5. Clones the template into your working VM           workshop-vm
#      with a random serial number and MAC address (needed for MDM enrollment)
#
# Keep the template (tahoe-workshop-266) as the clean original; use workshop-vm.
# The whole run is under `caffeinate` so an idle Mac does not sleep and pause the VM. The display
# may sleep and you can use other apps normally, but keep the Mac plugged in with the lid OPEN:
# closing a MacBook lid sleeps it regardless of caffeinate.
#
# Usage:
#   ./build.sh                 # do everything that is not done yet
#   ./build.sh --run           # ...then start the workshop VM
#   ./build.sh base            # only create the base VM (steps 1-3)
#   ./build.sh rebuild         # delete the template VM and workshop VM, rebuild both (asks first)
#   ./build.sh reinstall       # also delete the base VM and reinstall macOS from the IPSW (asks first)
#   ./build.sh -y ...          # do not ask for confirmation
#   ./build.sh ... -- <args>   # pass extra args to `packer build` (e.g. -- -on-error=abort)
# Environment: BASE_VM, TEMPLATE_VM, WORKSHOP_VM override the VM names.
set -eEuo pipefail
SCRIPT="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$SCRIPT")"

# Keep the Mac awake for the whole run (-i idle, -m disk, -s system sleep on AC power).
if [ -z "${BUILD_SH_AWAKE:-}" ] && command -v caffeinate >/dev/null; then
  BUILD_SH_AWAKE=1 exec caffeinate -ims "$SCRIPT" "$@"
fi

TEMPLATE="manageengine_macos26.6.2_tahoe-tart.pkr.hcl"
BASE_VM="${BASE_VM:-tahoe-base-266}"
WORKSHOP_VM="${WORKSHOP_VM:-workshop-vm}"
MIN_FREE_GB=60
# Keep in sync with disk_size_gb / disk_format in the template's source block.
DISK_SIZE_GB=100
DISK_FORMAT=asif

mode="build"; run_after=0; assume_yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    base|rebuild|reinstall) mode="$1" ;;
    --run) run_after=1 ;;
    -y|--yes) assume_yes=1 ;;
    --) shift; break ;;
    -h|--help) sed -n '2,/^set -e/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown argument: $1 (see ./build.sh --help)"; exit 2 ;;
  esac
  shift
done

say() { printf '\n==> %s\n' "$*"; }
confirm() {
  [ "$assume_yes" = 1 ] && return 0
  read -r -p "$1 [y/N] " reply
  [ "$reply" = "y" ] || [ "$reply" = "Y" ]
}

# --- 1. Host check ----------------------------------------------------------------------------
# First, so an Intel Mac or an old macOS fails fast instead of installing software it cannot use.
say "Checking this Mac"
./check-host.sh 26

# --- 2. Tools (Homebrew, tart, packer) --------------------------------------------------------
HOMEBREW_INSTALL_URL="${HOMEBREW_INSTALL_URL:-https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh}"

load_brew() { # put an installed-but-not-on-PATH Homebrew on PATH for this run
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; return 0; fi
  done
  return 1
}

ensure_brew() {
  command -v brew >/dev/null && return 0
  load_brew && return 0
  say "Homebrew is not installed. Installing it with the official installer (https://brew.sh)"
  echo "It may ask for your Mac password and to install the Xcode Command Line Tools."
  [ "$assume_yes" = 1 ] && export NONINTERACTIVE=1
  /bin/bash -c "$(curl -fsSL "$HOMEBREW_INSTALL_URL")"
  load_brew || { echo "Homebrew installed but 'brew' was not found. Open a new Terminal and re-run ./build.sh"; exit 1; }
  echo
  echo "Homebrew is installed. To use it in new Terminal windows, run the 'Next steps' commands the installer printed above."
}

ensure_tool() { # name, brew formula
  command -v "$1" >/dev/null && return 0
  ensure_brew
  say "Installing $1 (brew install $2)"
  brew install "$2"
}
ensure_tool tart cirruslabs/cli/tart
ensure_tool packer hashicorp/tap/packer

vm_exists() { tart list --format json 2>/dev/null | grep -q "\"Name\" : \"$1\""; }

# Single source of truth for the IPSW URL and the template VM name: the template's variable defaults.
tpl_var() { packer inspect "$TEMPLATE" | sed -n "s/^var\.$1: \"\(.*\)\"\$/\1/p"; }
IPSW_URL="$(tpl_var ipsw_url)"
TEMPLATE_VM="${TEMPLATE_VM:-$(tpl_var vm_name)}"
[ -n "$IPSW_URL" ] && [ -n "$TEMPLATE_VM" ] || { echo "Could not read ipsw_url/vm_name from $TEMPLATE"; exit 1; }

# --- optional clean-ups -----------------------------------------------------------------------
if [ "$mode" = "rebuild" ] || [ "$mode" = "reinstall" ]; then
  doomed=("$TEMPLATE_VM" "$WORKSHOP_VM"); [ "$mode" = "reinstall" ] && doomed+=("$BASE_VM")
  existing=(); for v in "${doomed[@]}"; do vm_exists "$v" && existing+=("$v"); done
  if [ ${#existing[@]} -gt 0 ]; then
    echo "This will DELETE these VMs and anything inside them: ${existing[*]}"
    confirm "Continue?" || { echo "Cancelled."; exit 1; }
    for v in "${existing[@]}"; do tart delete "$v"; done
  fi
fi

# --- 3. Base VM -------------------------------------------------------------------------------
free_gb() { df -k "$HOME" | awk 'NR==2 {printf "%d", $4/1024/1024}'; }
check_disk() {
  local free; free="$(free_gb)"
  if [ "$free" -lt "$MIN_FREE_GB" ]; then
    echo "Only ${free} GB free, need ${MIN_FREE_GB} GB or more. Free up space (delete failed VMs with 'tart delete'), then re-run."
    exit 1
  fi
}

create_base() {
  check_disk
  local partial="$BASE_VM.partial"
  vm_exists "$partial" && tart delete "$partial"
  say "Installing macOS into base VM '$BASE_VM' (one time; downloads about 17 GB the first time)"
  # Build under a temporary name so an interrupted install never leaves a half-made base behind.
  trap 'tart delete "$partial" >/dev/null 2>&1 || true' ERR INT TERM
  tart create --from-ipsw "$IPSW_URL" --disk-size "$DISK_SIZE_GB" --disk-format "$DISK_FORMAT" "$partial"
  tart rename "$partial" "$BASE_VM"
  trap - ERR INT TERM
}

if vm_exists "$BASE_VM"; then echo "Base VM '$BASE_VM' already exists, skipping."; else create_base; fi
[ "$mode" = "base" ] && { say "Base VM '$BASE_VM' is ready."; exit 0; }

# --- 4. Template VM ---------------------------------------------------------------------------
if vm_exists "$TEMPLATE_VM"; then
  echo "Template VM '$TEMPLATE_VM' already exists, skipping the build."
else
  check_disk
  if pmset -g batt 2>/dev/null | grep -q "Battery Power"; then
    echo "NOTE: running on battery. Plug in the charger and keep the lid open until this finishes."
  fi
  packer init "$TEMPLATE"
  # Build under a temporary name and rename on success, so a template that exists is always a
  # complete one, even if the build is hard-killed part way.
  building="$TEMPLATE_VM.building"
  vm_exists "$building" && tart delete "$building"
  say "Building '$TEMPLATE_VM' from '$BASE_VM': Setup Assistant automation + provisioning (about 20 minutes)"
  echo "Do not close the lid. If this fails, just run ./build.sh again; macOS is not reinstalled."
  packer build -var "base_vm=$BASE_VM" -var "vm_name=$building" "$@" "$TEMPLATE"
  tart rename "$building" "$TEMPLATE_VM"
fi

# --- 5. Workshop VM ---------------------------------------------------------------------------
if vm_exists "$WORKSHOP_VM"; then
  echo "Workshop VM '$WORKSHOP_VM' already exists, skipping."
else
  say "Creating your working VM '$WORKSHOP_VM' from the template"
  vm_exists "$WORKSHOP_VM.partial" && tart delete "$WORKSHOP_VM.partial"
  tart clone "$TEMPLATE_VM" "$WORKSHOP_VM.partial"
  tart set "$WORKSHOP_VM.partial" --display-refit --random-serial --random-mac
  tart rename "$WORKSHOP_VM.partial" "$WORKSHOP_VM"
fi

say "Done."
cat <<EOF
  Template (keep clean, do not run): $TEMPLATE_VM
  Your VM:                           $WORKSHOP_VM      login: admin / admin
  Start it:                          tart run $WORKSHOP_VM
  Share your home folder:            tart run $WORKSHOP_VM --dir=SharedFolder:~
  Start over from the template:      tart delete $WORKSHOP_VM && ./build.sh
EOF

if [ "$run_after" = 1 ]; then
  say "Starting $WORKSHOP_VM"
  exec tart run "$WORKSHOP_VM"
fi
