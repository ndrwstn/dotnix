# systems/nixos/desktop/hyprland.nix
# Hyprland configuration for NixOS systems.
{ config
, lib
, ...
}:

lib.mkIf (builtins.elem "hyprland" config._astn.machine.windowManagers) {
  # Hyprland and Wayland support - module handles package and portal automatically.
  programs.hyprland.enable = true;

  # Lock screen and idle daemon; hyprlock also registers its PAM service.
  programs.hyprlock.enable = true;
  services.hypridle.enable = true;

  # NixOS enables hypridle under graphical-session.target, which GDM reaches
  # before Hyprland imports WAYLAND_DISPLAY into the user manager. systemd then
  # skips hypridle on ConditionEnvironment=WAYLAND_DISPLAY and does not retry it
  # when the Wayland environment arrives. Bind it to the Hyprland session target
  # instead; Home Manager's Hyprland systemd integration imports the Wayland
  # environment and starts hyprland-session.target once the compositor is up.
  systemd.user.services.hypridle = {
    wantedBy = lib.mkForce [ "hyprland-session.target" ];
    after = [ "hyprland-session.target" ];
    partOf = [ "hyprland-session.target" ];
  };

  # Use GDM as the display manager (enabled in systems/nixos/desktop/default.nix).
  # GDM will automatically detect and show Hyprland as a session option.

  # Environment variables for Wayland.
  environment.variables = {
    # Force GTK to use Wayland backend.
    GDK_BACKEND = "wayland";

    # Qt Wayland backend.
    QT_QPA_PLATFORM = "wayland";
    QT_WAYLAND_DISABLE_WINDOWDECORATION = "1";

    # XDG session type.
    XDG_SESSION_TYPE = "wayland";
  };
}
