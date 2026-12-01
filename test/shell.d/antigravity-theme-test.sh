#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT

export HOME="$test_tmp/home"
export OMARCHY_PATH="$ROOT"
export PATH="$ROOT/bin:$PATH"
export XDG_RUNTIME_DIR="$test_tmp/runtime"
unset XDG_CONFIG_HOME ANTIGRAVITY_APP_DIR ANTIGRAVITY_CONFIG_PATH

mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
current="$HOME/.local/state/omarchy/current/theme"
next="$HOME/.local/state/omarchy/current/next-theme"
config_path="$HOME/.gemini/config/config.json"

render_theme() {
  rm -rf "$next" "$current"
  mkdir -p "$next" "$current"
  cp "$ROOT/themes/$1/colors.toml" "$next/colors.toml"
  [[ ! -f $ROOT/themes/$1/light.mode ]] || cp "$ROOT/themes/$1/light.mode" "$next/light.mode"
  omarchy-theme-set-templates
  cp "$next/antigravity.json" "$next/colors.toml" "$current/"
  rm -rf "$next"
}

# A CLI-only or remote server has ~/.gemini/config/config.json without
# ~/.config/Antigravity; theme switches must leave it untouched.
render_theme nord
mkdir -p "${config_path%/*}"
printf '{"keep":true}\n' >"$config_path"
omarchy-theme-set-antigravity
[[ $(<"$config_path") == '{"keep":true}' ]] || fail "CLI-only machines without ~/.config/Antigravity are left untouched"
if omarchy-theme-set-antigravity --activate 2>/dev/null; then
  fail "--activate fails when Antigravity Desktop has not been opened"
fi
pass "machines without Antigravity Desktop skip syncing and leave ~/.gemini/config untouched"

# Removing config.json before the first desktop sync creates it mode 0600 with
# THEME_MODE_INHERIT and the dark slot.
rm -f "$config_path"
mkdir -p "$HOME/.config/Antigravity"
omarchy-theme-set-antigravity
[[ $(stat -c '%a' "$config_path") == "600" ]] || fail "created config.json uses mode 0600"
jq -e '
  .userSettings.themeMode == "THEME_MODE_INHERIT" and
  .userSettings.customThemeSeedsDark.preset == "Omarchy" and
  .userSettings.customThemeSeedsDark.background == "#2e3440" and
  .userSettings.customThemeSeedsDark.foregroundOverride == "#d8dee9" and
  .userSettings.customThemeSeedsDark.primary == "#81a1c1" and
  (.userSettings | has("customThemeSeedsLight") | not)
' "$config_path" >/dev/null || fail "first dark sync populates customThemeSeedsDark with THEME_MODE_INHERIT"
pass "first sync creates config.json mode 0600 with THEME_MODE_INHERIT"

# Switching to a light theme populates customThemeSeedsLight while preserving
# unrelated settings and the existing dark slot.
jq '.account = "keep" | .userSettings.fontSize = 14' "$config_path" >"$test_tmp/seed.json"
mv "$test_tmp/seed.json" "$config_path"
render_theme catppuccin-latte
omarchy-theme-set-antigravity
jq -e '
  .account == "keep" and
  .userSettings.fontSize == 14 and
  .userSettings.customThemeSeedsDark.background == "#2e3440" and
  .userSettings.customThemeSeedsLight.preset == "Omarchy" and
  .userSettings.customThemeSeedsLight.background == "#eff1f5" and
  .userSettings.customThemeSeedsLight.foregroundOverride == "#4c4f69" and
  .userSettings.customThemeSeedsLight.primary == "#1e66f5"
' "$config_path" >/dev/null || fail "light switch updates customThemeSeedsLight and keeps dark slot and other settings"
pass "dark and light slots update independently while preserving unrelated settings"

# A theme or custom colors picked inside Antigravity stay picked on normal
# switches; the opposite slot still syncs, and --activate reclaims the slot.
jq '
  .userSettings.themeMode = "THEME_MODE_DARK" |
  .userSettings.customThemeSeedsDark = {"preset": "Dracula", "background": "#282a36"}
' "$config_path" >"$test_tmp/dracula.json"
mv "$test_tmp/dracula.json" "$config_path"
render_theme tokyo-night
omarchy-theme-set-antigravity
jq -e '
  .userSettings.themeMode == "THEME_MODE_DARK" and
  .userSettings.customThemeSeedsDark.preset == "Dracula" and
  .userSettings.customThemeSeedsDark.background == "#282a36"
' "$config_path" >/dev/null || fail "a user-chosen preset is preserved on normal switches"

render_theme rose-pine
omarchy-theme-set-antigravity
jq -e '
  .userSettings.customThemeSeedsDark.preset == "Dracula" and
  .userSettings.customThemeSeedsLight.background == "#faf4ed"
' "$config_path" >/dev/null || fail "light slot still syncs when dark slot is user-chosen"

render_theme tokyo-night
omarchy-theme-set-antigravity --activate
jq -e '
  .userSettings.themeMode == "THEME_MODE_INHERIT" and
  .userSettings.customThemeSeedsDark.preset == "Omarchy" and
  .userSettings.customThemeSeedsDark.background == "#1a1b26"
' "$config_path" >/dev/null || fail "--activate reclaims the slot and restores THEME_MODE_INHERIT"
pass "user-chosen themes stay picked until --activate reclaims the slot"

# Invalid or unresolved palettes and corrupt config.json skip cleanly without
# clobbering the existing config or failing the theme switch.
cp "$config_path" "$test_tmp/good-config.json"
cp "$current/antigravity.json" "$test_tmp/good-palette.json"
for filter in \
  '.seeds.background = "{{ unresolved }}"' \
  '.seeds.primary = "#12345"' \
  '.seeds.unknown = "#ffffff"' \
  '.mode = "sepia"' \
  '.seeds.preset = ""'; do
  jq "$filter" "$test_tmp/good-palette.json" >"$current/antigravity.json"
  omarchy-theme-set-antigravity 2>/dev/null || fail "invalid palette must not fail normal theme switches ($filter)"
  cmp -s "$test_tmp/good-config.json" "$config_path" || fail "invalid palette must keep the last good config ($filter)"
  if omarchy-theme-set-antigravity --activate 2>/dev/null; then
    fail "--activate must fail on an invalid palette ($filter)"
  fi
done
cp "$test_tmp/good-palette.json" "$current/antigravity.json"

printf '{broken json\n' >"$config_path"
omarchy-theme-set-antigravity 2>/dev/null || fail "corrupt config.json must not fail normal theme switches"
[[ $(<"$config_path") == "{broken json" ]] || fail "corrupt config.json must not be clobbered"
if omarchy-theme-set-antigravity --activate 2>/dev/null; then
  fail "--activate must fail on corrupt config.json"
fi
pass "invalid palettes and corrupt config.json skip cleanly without failing the switch"

# Symlinked config.json is written through, and custom XDG_CONFIG_HOME paths
# (including spaces) are respected.
mkdir -p "$test_tmp/dotfiles" "$test_tmp/custom config/Antigravity"
cp "$test_tmp/good-config.json" "$test_tmp/dotfiles/config.json"
ln -sfn "$test_tmp/dotfiles/config.json" "$config_path"
render_theme gruvbox
XDG_CONFIG_HOME="$test_tmp/custom config" omarchy-theme-set-antigravity
[[ -L $config_path ]] || fail "symlinked config.json stays a symlink"
jq -e '.userSettings.customThemeSeedsDark.background == "#282828"' "$test_tmp/dotfiles/config.json" >/dev/null ||
  fail "symlink target receives the updated theme"
pass "symlinked config.json and custom XDG_CONFIG_HOME are supported"

# Every bundled stock theme renders a valid Antigravity palette with resolved
# 6-digit hex colors.
for theme_dir in "$ROOT"/themes/*/; do
  theme_name=${theme_dir%/}
  theme_name=${theme_name##*/}
  render_theme "$theme_name"
  omarchy-theme-set-antigravity --activate || fail "stock theme $theme_name failed Antigravity validation"
done
pass "every stock theme renders and validates cleanly for Antigravity"
