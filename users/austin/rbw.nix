# users/austin/rbw.nix
#
# Bitwarden CLI + SSH agent, replacing 1Password's CLI and agent.
# Agenix is not involved here and is intentionally left untouched.
{ config, pkgs, lib, ... }:

let
  # rbw-agent's socket. Linux uses XDG_RUNTIME_DIR; Darwin uses the per-user
  # temporary directory. The stable ~/.ssh/rbw-agent.sock symlink lets
  # IdentityAgent point at one path on both platforms.
  #
  # Use the absolute /usr/bin/getconf: nix-darwin's activation script does not
  # necessarily have /usr/bin on PATH, and an empty result creates a broken
  # /rbw-<uid>/ssh-agent-socket symlink.
  rbwSocket =
    if pkgs.stdenv.isDarwin
    then "$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)/rbw-$(id -u)/ssh-agent-socket"
    else "\${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/rbw/ssh-agent-socket";

  stableSocket = "${config.home.homeDirectory}/.ssh/rbw-agent.sock";

  # Full master password only: no PIN, no biometric, no remembered unlock.
  # pinentry-tty is the terminal prompt. Revisit pinentry-gnome3 /
  # pinentry_mac / pinentry-curses later if the terminal prompt is awkward.
  pinentry = "${pkgs.pinentry-tty}/bin/pinentry-tty";

  rbwConfig = {
    email = "austin@impetuo.us";
    base_url = "https://vault.impetuo.us";
    identity_url = "https://vault.impetuo.us/identity";
    ui_url = "https://vault.impetuo.us";
    lock_timeout = 7200;
    sync_interval = 3600;
    pinentry = pinentry;
  };
in
{
  home.packages = [
    pkgs.rbw
    pkgs.pinentry-tty
  ];

  # rbw hardcodes directories::ProjectDirs on macOS: config and data land in
  # ~/Library/Application Support/rbw and XDG_CONFIG_HOME is ignored. That is
  # insane for a CLI; rbw should honor XDG. Leaving it at rbw's default (no
  # symlink) until it does. TODO: file an upstream issue for XDG support.
  # `force` replaces the file that `rbw config set` created manually before
  # the Nix config existed.
  xdg.configFile = lib.mkIf (!pkgs.stdenv.isDarwin) {
    "rbw/config.json".text = builtins.toJSON rbwConfig;
  };

  # macOS: this is where rbw actually reads its config, unfortunately.
  home.file = lib.mkIf pkgs.stdenv.isDarwin {
    "Library/Application Support/rbw/config.json" = {
      text = builtins.toJSON rbwConfig;
      force = true;
    };
  };

  # Create the stable socket symlink at activation time so fresh shells and
  # GUI sessions do not depend on a shell having been started first. The
  # target may not exist until `rbw unlock`; a dangling symlink is fine.
  home.activation.rbwSocketLink = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    _rbw_sock="${rbwSocket}"
    $DRY_RUN_CMD mkdir -p "$HOME/.ssh"
    $DRY_RUN_CMD ln -sfn "$_rbw_sock" "${stableSocket}"
    unset _rbw_sock
  '';

  programs.zsh.initContent = lib.mkAfter ''
    # rbw: full master password, no PIN/biometric/remembered unlock.
    # Point SSH at rbw's socket only in local shells; over SSH, keep sshd's
    # forwarded SSH_AUTH_SOCK. `rbw unlock` starts the agent on demand.
    if [ -z "$SSH_CONNECTION" ] && command -v rbw >/dev/null 2>&1; then
      _rbw_sock="${rbwSocket}"
      mkdir -p "$HOME/.ssh"
      ln -sfn "$_rbw_sock" "${stableSocket}"
      export SSH_AUTH_SOCK="${stableSocket}"
      unset _rbw_sock
    fi
  '';
}
