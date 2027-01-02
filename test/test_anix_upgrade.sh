#!/usr/bin/env bash

set -euo pipefail

upgrade=$(command -v anix-upgrade)
test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT

mock_bin="$test_root/bin"
mkdir -p "$mock_bin"

cat > "$mock_bin/atsudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ANIX_UPGRADE_TEST_LOG"
if [[ "${ANIX_UPGRADE_FAIL_REBUILD:-0}" == "1" && "$*" == *"nixos-rebuild"* ]]; then
  exit 1
fi
EOF
cat > "$mock_bin/nixos-version" <<'EOF'
#!/usr/bin/env bash
echo 26.05
EOF
cat > "$mock_bin/hostname" <<'EOF'
#!/usr/bin/env bash
echo test-host
EOF
cat > "$mock_bin/nix" <<'EOF'
#!/usr/bin/env bash
printf 'NIX_PATH=%s nix %s\n' "${NIX_PATH:-}" "$*" >> "$ANIX_UPGRADE_TEST_LOG"
if [[ "$*" == "eval --impure --raw --expr builtins.currentSystem" ]]; then
  printf 'x86_64-linux'
elif [[ "$*" == eval\ --raw\ *legacyPackages.x86_64-linux.path ]]; then
  printf '/nix/store/mock-nixpkgs'
elif [[ "$*" == eval\ --impure\ --raw\ *#nixosConfigurations.test-host.config\ --apply\ * ]]; then
  # First line: the pending fdeMaintenance LUKS UUID ("-" for none); then devices.
  [[ "${ANIX_UPGRADE_TEST_LUKS_EVAL_FAIL:-0}" != "1" ]] || exit 1
  printf '%s' "${ANIX_UPGRADE_TEST_MAINT_UUID:--}"
  [[ -z "${ANIX_UPGRADE_TEST_LUKS_DEVICES:-}" ]] || printf '\n%s' "$ANIX_UPGRADE_TEST_LUKS_DEVICES"
elif [[ "$*" == run\ *#home-manager\ --\ switch\ -f\ * ]]; then
  [[ "${ANIX_UPGRADE_FAIL_HOME:-0}" != "1" ]]
else
  echo "Unexpected nix invocation: $*" >&2
  exit 1
fi
EOF
cat > "$mock_bin/findmnt" <<'EOF'
#!/usr/bin/env bash
if [[ "${ANIX_UPGRADE_TEST_CRYPT_ROOT:-0}" == "1" ]]; then echo /dev/mapper/cryptroot; else echo /dev/sda2; fi
EOF
cat > "$mock_bin/lsblk" <<'EOF'
#!/usr/bin/env bash
crypt="${ANIX_UPGRADE_TEST_CRYPT_ROOT:-0}"
case "$*" in
  "-nso TYPE "*) if [[ "$crypt" == "1" ]]; then printf 'crypt\npart\ndisk\n'; else printf 'part\ndisk\n'; fi ;;
  "-nspo FSTYPE,UUID "*) if [[ "$crypt" == "1" ]]; then printf 'ext4 1111-root\ncrypto_LUKS 2222-luks\n\n'; fi ;;
  "-ndo FSTYPE "*)
    # LUKS devices present on the mock machine: the encrypted root's, plus extras.
    present="${ANIX_UPGRADE_TEST_PRESENT_LUKS:-}"
    [[ "$crypt" != "1" ]] || present="/dev/disk/by-uuid/2222-luks $present"
    for d in $present; do [[ "$d" == "${*: -1}" ]] && { echo crypto_LUKS; exit 0; }; done
    exit 32 ;;
  *) echo "Unexpected lsblk invocation: $*" >&2; exit 1 ;;
esac
EOF
cat > "$mock_bin/home-manager" <<'EOF'
#!/usr/bin/env bash
printf 'NIX_PATH=%s home-manager %s\n' "${NIX_PATH:-}" "$*" >> "$ANIX_UPGRADE_TEST_LOG"
[[ "${ANIX_UPGRADE_FAIL_HOME:-0}" != "1" ]]
EOF
chmod +x "$mock_bin"/*

make_source() {
  local path=$1
  local version=$2
  local mode=${3:-}

  mkdir -p "$path/pkgs/nixos"
  mkdir -p "$path/pkgs/nixos/configurations"
  printf 'v0.0.0\n' > "$path/ANIX_VERSION"
  printf '%s\n' "$version" > "$path/NIXOS_VERSION"
  printf 'local-build = false;\n' > "$path/pkgs/nixos/dependencies.nix"
  printf '{}\n' > "$path/pkgs/nixos/configurations/test-host.nix"
  if [[ -n "$mode" ]]; then
    printf '%s\n' "$mode" > "$path/NIXOS_REBUILD_MODE"
  fi
  git -C "$path" init -q
  git -C "$path" add .
}

run_upgrade() {
  local case_name=$1
  local source=$2
  local case_home="$test_root/$case_name"

  mkdir -p "$case_home/sources"
  printf 'v0.0.0\n' > "$case_home/.anix-version"
  ANIX_UPGRADE_TEST_LOG="$case_home/commands.log" \
    HOME="$case_home" \
    PATH="$mock_bin:$PATH" \
    "$upgrade" --source "$source"
}

flake_source="$test_root/flake-source"
make_source "$flake_source" 26.05 flake
run_upgrade flake "$flake_source"
grep -Fq "NIXPKGS_ALLOW_UNFREE=1 nixos-rebuild switch --flake $test_root/flake/sources/anixpkgs#test-host --impure" \
  "$test_root/flake/commands.log"
if grep -Fq 'nix-channel' "$test_root/flake/commands.log"; then
  echo "flake rebuild unexpectedly changed channels" >&2
  exit 1
fi

legacy_source="$test_root/legacy-source"
make_source "$legacy_source" 25.11
run_upgrade legacy "$legacy_source"
grep -Fq 'nix-channel --add https://nixos.org/channels/nixos-25.11 nixpkgs' "$test_root/legacy/commands.log"
grep -Fxq "NIXPKGS_ALLOW_UNFREE=1 nixos-rebuild switch -I nixos-config=$test_root/legacy/sources/anixpkgs/pkgs/nixos/configurations/test-host.nix" \
  "$test_root/legacy/commands.log"

restore_home="$test_root/restore"
mkdir -p "$restore_home/sources/anixpkgs"
printf 'keep me\n' > "$restore_home/sources/anixpkgs/sentinel"
printf 'v0.0.0\n' > "$restore_home/.anix-version"
if ANIX_UPGRADE_TEST_LOG="$restore_home/commands.log" \
  ANIX_UPGRADE_FAIL_REBUILD=1 \
  HOME="$restore_home" \
  PATH="$mock_bin:$PATH" \
  "$upgrade" --source "$flake_source"; then
  echo "failed rebuild unexpectedly succeeded" >&2
  exit 1
fi
grep -Fxq 'keep me' "$restore_home/sources/anixpkgs/sentinel"

relative_home="$test_root/relative"
mkdir -p "$relative_home/sources/anixpkgs"
printf 'keep me\n' > "$relative_home/sources/anixpkgs/sentinel"
printf 'v0.0.0\n' > "$relative_home/.anix-version"
if ANIX_UPGRADE_TEST_LOG="$relative_home/commands.log" \
  HOME="$relative_home" PATH="$mock_bin:$PATH" \
  "$upgrade" --source relative/path; then
  echo "relative source unexpectedly succeeded" >&2
  exit 1
fi
grep -Fxq 'keep me' "$relative_home/sources/anixpkgs/sentinel"

same_source_home="$test_root/same-source"
mkdir -p "$same_source_home/sources/anixpkgs"
printf 'keep me\n' > "$same_source_home/sources/anixpkgs/sentinel"
printf 'v0.0.0\n' > "$same_source_home/.anix-version"
if ANIX_UPGRADE_TEST_LOG="$same_source_home/commands.log" \
  HOME="$same_source_home" PATH="$mock_bin:$PATH" \
  "$upgrade" --source "$same_source_home/sources/anixpkgs"; then
  echo "managed source tree unexpectedly accepted itself as input" >&2
  exit 1
fi
grep -Fxq 'keep me' "$same_source_home/sources/anixpkgs/sentinel"

missing_sources_home="$test_root/missing-sources"
missing_sources_cwd="$test_root/unrelated-cwd"
mkdir -p "$missing_sources_home" "$missing_sources_cwd/anixpkgs"
printf 'keep me\n' > "$missing_sources_cwd/anixpkgs/sentinel"
if (
  cd "$missing_sources_cwd"
  ANIX_UPGRADE_TEST_LOG="$missing_sources_home/commands.log" \
    HOME="$missing_sources_home" PATH="$mock_bin:$PATH" \
    "$upgrade" --source "$flake_source"
); then
  echo "missing sources directory unexpectedly succeeded" >&2
  exit 1
fi
grep -Fxq 'keep me' "$missing_sources_cwd/anixpkgs/sentinel"

# Encrypted-root guard: refuse targets that would drop the root's LUKS device.
luks_case() {
  local case_name=$1 source=$2
  shift 2
  local case_home="$test_root/$case_name"
  mkdir -p "$case_home/sources/anixpkgs"
  printf 'keep me\n' > "$case_home/sources/anixpkgs/sentinel"
  printf 'v0.0.0\n' > "$case_home/.anix-version"
  env ANIX_UPGRADE_TEST_LOG="$case_home/commands.log" ANIX_UPGRADE_TEST_CRYPT_ROOT=1 \
    HOME="$case_home" PATH="$mock_bin:$PATH" "$@" "$upgrade" --source "$source" \
    > "$case_home/output.log" 2>&1
}
expect_refused() {
  local case_name=$1
  shift
  if luks_case "$case_name" "$@"; then
    echo "$case_name: upgrade of an encrypted-root machine unexpectedly succeeded" >&2
    exit 1
  fi
  grep -Fq 'Refusing to upgrade' "$test_root/$case_name/output.log"
  grep -Fxq 'keep me' "$test_root/$case_name/sources/anixpkgs/sentinel"
  if grep -Fq 'nixos-rebuild' "$test_root/$case_name/commands.log" 2>/dev/null; then
    echo "$case_name: refused upgrade still ran nixos-rebuild" >&2
    exit 1
  fi
}
expect_rebuilt() {
  local case_name=$1
  shift
  luks_case "$case_name" "$@"
  grep -Fq 'nixos-rebuild switch' "$test_root/$case_name/commands.log"
}
expect_refused luks-none "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=
expect_refused luks-eval-fail "$flake_source" ANIX_UPGRADE_TEST_LUKS_EVAL_FAIL=1
expect_refused luks-legacy "$legacy_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/2222-luks
expect_rebuilt luks-match "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/2222-luks
if grep -Fq 'Warning' "$test_root/luks-match/output.log"; then
  echo "matching LUKS device unexpectedly warned" >&2
  exit 1
fi
# A target naming another LUKS device: refused when it does not exist here,
# only warned about when it does.
expect_refused luks-mismatch "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/9999-other
expect_rebuilt luks-mismatch-present "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/9999-other ANIX_UPGRADE_TEST_PRESENT_LUKS=/dev/disk/by-uuid/9999-other
grep -Fq 'do not mention the current root' "$test_root/luks-mismatch-present/output.log"
expect_rebuilt luks-override "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES= ANIX_UPGRADE_ALLOW_NO_LUKS=1
# An encrypted machine whose target also needs a LUKS device it does not have.
expect_refused luks-extra-missing "$flake_source" ANIX_UPGRADE_TEST_LUKS_DEVICES=$'/dev/disk/by-uuid/2222-luks\n/dev/disk/by-uuid/7777-gone'
grep -Fq '/dev/disk/by-uuid/7777-gone' "$test_root/luks-extra-missing/output.log"

# Unencrypted machines: a target booting from a LUKS device this machine does
# not have is refused, unless fdeMaintenance is set up to create it.
plain=(ANIX_UPGRADE_TEST_CRYPT_ROOT=0)
expect_rebuilt plain-no-luks "$flake_source" "${plain[@]}"
expect_refused plain-missing "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/5555-new
grep -Fq 'do not exist on this machine' "$test_root/plain-missing/output.log"
expect_rebuilt plain-maintenance "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/5555-new ANIX_UPGRADE_TEST_MAINT_UUID=5555-new
grep -Fq 'fde-maintenance boot entry creates it' "$test_root/plain-maintenance/output.log"
expect_refused plain-other-maintenance "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/5555-new ANIX_UPGRADE_TEST_MAINT_UUID=8888-else
expect_rebuilt plain-present-data "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/6666-data ANIX_UPGRADE_TEST_PRESENT_LUKS=/dev/disk/by-uuid/6666-data
expect_rebuilt plain-override "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_DEVICES=/dev/disk/by-uuid/5555-new ANIX_UPGRADE_ALLOW_MISSING_LUKS=1
expect_rebuilt plain-eval-fail "$flake_source" "${plain[@]}" ANIX_UPGRADE_TEST_LUKS_EVAL_FAIL=1
grep -Fq 'skipping the encrypted-root check' "$test_root/plain-eval-fail/output.log"

if [[ -z "${ANIX_UPGRADE_STANDALONE_BIN:-}" ]]; then
  echo "ANIX_UPGRADE_STANDALONE_BIN is required" >&2
  exit 1
fi

standalone_home="$test_root/standalone"
mkdir -p "$standalone_home/sources/anixpkgs" "$standalone_home/.config/home-manager"
printf 'old source\n' > "$standalone_home/sources/anixpkgs/sentinel"
printf 'v0.0.0\n' > "$standalone_home/.anix-version"
printf '{}\n' > "$standalone_home/.config/home-manager/home.nix"
ANIX_UPGRADE_TEST_LOG="$standalone_home/commands.log" \
  HOME="$standalone_home" XDG_CONFIG_HOME="$standalone_home/.config" PATH="$mock_bin:$PATH" \
  "$ANIX_UPGRADE_STANDALONE_BIN" --source "$flake_source"
grep -Fq "NIX_PATH=nixpkgs=/nix/store/mock-nixpkgs" "$standalone_home/commands.log"
grep -Fq \
  "nix run $standalone_home/sources/anixpkgs#home-manager -- switch -f $standalone_home/.config/home-manager/home.nix" \
  "$standalone_home/commands.log"

standalone_restore_home="$test_root/standalone-restore"
mkdir -p "$standalone_restore_home/sources/anixpkgs" "$standalone_restore_home/.config/home-manager"
printf 'keep me\n' > "$standalone_restore_home/sources/anixpkgs/sentinel"
printf 'v0.0.0\n' > "$standalone_restore_home/.anix-version"
printf '{}\n' > "$standalone_restore_home/.config/home-manager/home.nix"
if ANIX_UPGRADE_TEST_LOG="$standalone_restore_home/commands.log" \
  ANIX_UPGRADE_FAIL_HOME=1 \
  HOME="$standalone_restore_home" XDG_CONFIG_HOME="$standalone_restore_home/.config" PATH="$mock_bin:$PATH" \
  "$ANIX_UPGRADE_STANDALONE_BIN" --source "$flake_source"; then
  echo "failed standalone switch unexpectedly succeeded" >&2
  exit 1
fi
grep -Fxq 'keep me' "$standalone_restore_home/sources/anixpkgs/sentinel"

standalone_legacy_home="$test_root/standalone-legacy"
mkdir -p "$standalone_legacy_home/sources" "$standalone_legacy_home/.config/home-manager"
printf 'v0.0.0\n' > "$standalone_legacy_home/.anix-version"
printf '{}\n' > "$standalone_legacy_home/.config/home-manager/home.nix"
ANIX_UPGRADE_TEST_LOG="$standalone_legacy_home/commands.log" \
  HOME="$standalone_legacy_home" XDG_CONFIG_HOME="$standalone_legacy_home/.config" PATH="$mock_bin:$PATH" \
  "$ANIX_UPGRADE_STANDALONE_BIN" --source "$legacy_source"
grep -Fq \
  "home-manager switch -f $standalone_legacy_home/.config/home-manager/home.nix" \
  "$standalone_legacy_home/commands.log"
if grep -Fq '#home-manager' "$standalone_legacy_home/commands.log"; then
  echo "legacy standalone upgrade unexpectedly used the target flake" >&2
  exit 1
fi
