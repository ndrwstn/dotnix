# users/austin/nixos/hyprland/idle.nix
# Idle locking for the Hyprland session.
{ pkgs, autopkgs, ... }:

let
  hyprsaver = "${autopkgs.hyprsaver}/bin/hyprsaver";
  hyprlock = "${pkgs.hyprlock}/bin/hyprlock";
  pkill = "${pkgs.procps}/bin/pkill";
  pidof = "${pkgs.procps}/bin/pidof";
  loginctl = "${pkgs.systemd}/bin/loginctl";
  rm = "${pkgs.coreutils}/bin/rm";

  # Set once the lock delay has elapsed while the screensaver is still showing.
  # The screensaver keeps capturing input; the next activity event turns this
  # into an immediate lock request instead of replacing the saver up front.
  pendingFlag = "$XDG_RUNTIME_DIR/hypridle-lock-pending";

  # Explicit lock requests (loginctl lock-session, lock before sleep) replace
  # the screensaver immediately.
  lock = pkgs.writeShellScript "hypr-idle-lock" ''
    set -eu
    ${rm} -f "${pendingFlag}"
    ${pkill} -x hyprsaver || true
    ${pidof} hyprlock >/dev/null || exec ${hyprlock}
  '';

  # Idle delay elapsed: start the screensaver unless a lock is already up.
  startSaver = pkgs.writeShellScript "hypr-idle-start-saver" ''
    set -eu
    ${rm} -f "${pendingFlag}"
    if ${pidof} hyprlock >/dev/null; then
      exit 0
    fi
    exec ${hyprsaver}
  '';

  # Lock delay elapsed: keep the screensaver running and record that the
  # next activity event must show the lock screen. If the saver is no longer
  # covering the desktop, lock immediately instead of leaving it exposed.
  markPending = pkgs.writeShellScript "hypr-idle-mark-lock-pending" ''
    set -eu
    if ${pidof} hyprlock >/dev/null; then
      exit 0
    fi
    if ${pidof} hyprsaver >/dev/null; then
      : > "${pendingFlag}"
    else
      ${loginctl} lock-session
    fi
  '';

  # Activity while the screensaver is up: dismiss it, and if the lock deadline
  # has passed, lock so the password prompt replaces the screensaver.
  resume = pkgs.writeShellScript "hypr-idle-resume" ''
    set -eu
    ${hyprsaver} --quit >/dev/null 2>&1 || true
    if [ ! -e "${pendingFlag}" ]; then
      exit 0
    fi
    ${rm} -f "${pendingFlag}"
    if ! ${pidof} hyprlock >/dev/null; then
      ${loginctl} lock-session
    fi
  '';
in
{
  xdg.configFile."hypr/hypridle.conf".text = ''
    general {
      lock_cmd = ${lock}
      before_sleep_cmd = ${loginctl} lock-session
      after_sleep_cmd = hyprctl dispatch dpms on
    }

    listener {
      timeout = 1200
      on-timeout = ${startSaver}
      on-resume = ${resume}
    }

    listener {
      timeout = 3600
      on-timeout = ${markPending}
    }

    listener {
      timeout = 7200
      on-timeout = hyprctl dispatch dpms off
      on-resume = hyprctl dispatch dpms on
    }
  '';

  xdg.configFile."hypr/hyprlock.conf".text = ''
    background {
      color = rgba(30, 30, 46, 1)
    }

    input-field {
      size = 320, 55
      outline_thickness = 2
      dots_size = 0.25
      dots_spacing = 0.3
      dots_center = true
      outer_color = rgba(137, 180, 250, 1)
      inner_color = rgba(49, 51, 68, 1)
      font_color = rgba(205, 214, 244, 1)
      fade_on_empty = false
      placeholder_text = Input Password...
    }
  '';
}
