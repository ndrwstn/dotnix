# users/austin/nixos/hyprland/idle.nix
# Idle locking for the Hyprland session.
{ pkgs, autopkgs, ... }:

let
  hyprsaver = "${autopkgs.hyprsaver}/bin/hyprsaver";
in
{
  xdg.configFile."hypr/hypridle.conf".text = ''
    general {
      lock_cmd = ${pkgs.procps}/bin/pkill -x hyprsaver || true; pidof hyprlock || hyprlock
      before_sleep_cmd = ${pkgs.systemd}/bin/loginctl lock-session
      after_sleep_cmd = hyprctl dispatch dpms on
    }

    listener {
      timeout = 1200
      on-timeout = pidof hyprlock || ${hyprsaver}
      on-resume = ${hyprsaver} --quit || true
    }

    listener {
      timeout = 3600
      on-timeout = ${pkgs.systemd}/bin/loginctl lock-session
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
