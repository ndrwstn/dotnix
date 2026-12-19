# systems/darwin/disable-background-services.nix
{ config, lib, pkgs, ... }:
let
  primaryUser = config.system.primaryUser;
in
{
  # Disable unwanted background services for apps managed by Nix
  # These apps should only run when manually opened, no auto-updates

  # Method 1: Override user-level services with disabled versions
  launchd.user.agents."us.zoom.updater" = {
    serviceConfig = {
      Disabled = true;
      Label = "us.zoom.updater";
    };
  };

  launchd.user.agents."us.zoom.updater.login.check" = {
    serviceConfig = {
      Disabled = true;
      Label = "us.zoom.updater.login.check";
    };
  };

  launchd.user.agents."com.google.keystone.agent" = {
    serviceConfig = {
      Disabled = true;
      Label = "com.google.keystone.agent";
    };
  };

  launchd.user.agents."com.google.keystone.xpcservice" = {
    serviceConfig = {
      Disabled = true;
      Label = "com.google.keystone.xpcservice";
    };
  };

  # Method 2: Use activation scripts to disable services via launchctl
  system.activationScripts.postActivation.text = ''
    ANY_CHANGED=false
    NEEDS_MANUAL=false
    UNKNOWN_SERVICES=false
    CHANGED_SERVICES=()
    MANUAL_SERVICES=()

    GUI_USER=${lib.escapeShellArg primaryUser}
    if GUI_UID="$(id -u "$GUI_USER" 2>/dev/null)"; then
      GUI_DOMAIN="gui/$GUI_UID"

      disable_user_service() {
        local label="$1"
        if launchctl disable "$GUI_DOMAIN/$label" 2>/dev/null; then
          CHANGED_SERVICES+=("$label")
        else
          echo "Warning: failed to disable $GUI_DOMAIN/$label" >&2
        fi
      }

      disable_user_service "us.zoom.updater"
      disable_user_service "us.zoom.updater.login.check"
      disable_user_service "com.google.keystone.agent"
      disable_user_service "com.google.keystone.xpcservice"
    else
      echo "Warning: unable to determine UID for primary user '$GUI_USER'; skipping user launchd service disables" >&2
      UNKNOWN_SERVICES=true
    fi

    SYSTEM_DISABLED_OUTPUT=""
    SYSTEM_QUERY_OK=false
    if SYSTEM_DISABLED_OUTPUT="$(sudo launchctl print-disabled system 2>/dev/null)" \
      && [[ "$SYSTEM_DISABLED_OUTPUT" == *"disabled services"* ]]; then
      SYSTEM_QUERY_OK=true
    fi

    check_system_service() {
      local label="$1"
      local line
      line="$(printf '%s\n' "$SYSTEM_DISABLED_OUTPUT" | grep -F "\"$label\" =>" | head -n 1 || true)"

      case "$line" in
        *"=> disabled"*)
          ;;
        *"=> enabled"*)
          echo "✗ $label is still enabled"
          NEEDS_MANUAL=true
          MANUAL_SERVICES+=("$label")
          ;;
        "")
          echo "Info: $label is not registered (unavailable)"
          ;;
        *)
          echo "Unable to determine launchd state for $label: $line"
          UNKNOWN_SERVICES=true
          ;;
      esac
    }

    if [[ "$SYSTEM_QUERY_OK" = true ]]; then
      check_system_service "us.zoom.ZoomDaemon"
      check_system_service "com.google.GoogleUpdater.wake.system"
      check_system_service "com.google.keystone.daemon"
    else
      echo "Warning: unable to query launchd disabled services; cannot verify system daemons" >&2
      UNKNOWN_SERVICES=true
    fi

    if [[ ''${#CHANGED_SERVICES[@]} -gt 0 ]]; then
      ANY_CHANGED=true
    fi

    if [[ "$ANY_CHANGED" = true ]]; then
      echo "Disabled background services: $(IFS=", "; echo "''${CHANGED_SERVICES[*]}")"
    fi

    if [[ "$NEEDS_MANUAL" = true ]]; then
      echo "Manual action required: disable system daemons with sudo"
      for label in "''${MANUAL_SERVICES[@]}"; do
        echo "  sudo launchctl disable system/$label"
      done
    fi

    if [[ "$UNKNOWN_SERVICES" = true ]]; then
      echo "Warning: unable to determine the state of one or more launchd services"
    fi
  '';
}
