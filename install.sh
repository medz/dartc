#!/bin/sh
# Installs dartc on macOS or Linux from the releases on GitHub.
#
#   curl -fsSL https://raw.githubusercontent.com/medz/dartc/main/install.sh | sh
#
# An argument names a release, such as v0.8.5, in place of the latest one.
# DARTC_INSTALL is the directory to install in, ~/.dartc by default, and
# DARTC_NO_MODIFY_PATH=1 leaves the startup file of the shell as it is.
set -eu

fail() {
  echo "error: $*" >&2
  exit 1
}

# Nothing runs before all of the script has arrived.
main() {
  case "$(uname -s)" in
    Darwin) system=macos ;;
    Linux) system=linux ;;
    *) fail "this script is for macOS and Linux, see $releases" ;;
  esac
  case "$(uname -m)" in
    x86_64 | amd64) processor=x64 ;;
    arm64 | aarch64) processor=arm64 ;;
    *) fail "there is no dartc for $(uname -m)" ;;
  esac
  # A shell that Rosetta translates says x86_64 on Apple silicon.
  if [ "$system-$processor" = macos-x64 ] &&
    [ "$(sysctl -n sysctl.proc_translated 2> /dev/null)" = 1 ]; then
    processor=arm64
  fi
  command -v curl > /dev/null || fail 'curl is not installed'
  command -v xz > /dev/null || [ "$system" = macos ] ||
    fail 'xz is not installed'

  archive="dartc-${system}_$processor.tar.xz"
  if [ $# -gt 0 ]; then
    from="$releases/download/$1"
  else
    from="$releases/latest/download"
  fi

  temporary="$(mktemp -d)"
  trap 'rm -rf "$temporary"' EXIT
  echo "Downloading $from/$archive"
  curl -fSL --progress-bar -o "$temporary/$archive" "$from/$archive" ||
    fail "cannot download $archive"
  curl -fsSL -o "$temporary/SHA256SUMS" "$from/SHA256SUMS" ||
    fail 'cannot download SHA256SUMS'
  expected="$(grep " $archive\$" "$temporary/SHA256SUMS" | cut -d ' ' -f 1)"
  if command -v sha256sum > /dev/null; then
    actual="$(sha256sum "$temporary/$archive" | cut -d ' ' -f 1)"
  else
    actual="$(shasum -a 256 "$temporary/$archive" | cut -d ' ' -f 1)"
  fi
  [ -n "$expected" ] && [ "$actual" = "$expected" ] ||
    fail "$archive does not have its checksum"

  directory="${DARTC_INSTALL:-$HOME/.dartc}/bin"
  mkdir -p "$directory"
  tar -xf "$temporary/$archive" -C "$temporary" dartc
  # Moving replaces a dartc that is running.
  mv -f "$temporary/dartc" "$directory/dartc"
  echo "Installed dartc in $directory"
  add_to_path "$directory"
}

add_to_path() {
  case ":$PATH:" in
    *":$1:"*) return ;;
  esac
  line="export PATH=\"$1:\$PATH\""
  case "$(basename "${SHELL:-sh}")" in
    zsh) file="${ZDOTDIR:-$HOME}/.zshrc" ;;
    bash)
      file="$HOME/.bashrc"
      # A terminal on macOS starts a login shell, which reads the first of
      # these that there is. A new one would hide one that comes after it.
      if [ "$(uname -s)" = Darwin ]; then
        for file in "$HOME/.bash_profile" "$HOME/.bash_login" \
          "$HOME/.profile"; do
          [ ! -e "$file" ] || break
        done
        [ -e "$file" ] || file="$HOME/.bash_profile"
      fi
      ;;
    fish)
      file="$HOME/.config/fish/config.fish"
      line="fish_add_path \"$1\""
      ;;
    *) file= ;;
  esac
  if [ -z "$file" ] || [ "${DARTC_NO_MODIFY_PATH:-}" = 1 ]; then
    echo "Add it to your PATH: $line"
    return
  fi
  if ! grep -qxF "$line" "$file" 2> /dev/null; then
    mkdir -p "$(dirname "$file")"
    printf '\n%s\n' "$line" >> "$file"
  fi
  echo "Added it to PATH in $file. Open a new terminal, then run: dartc --help"
}

releases=https://github.com/medz/dartc/releases
main "$@"
