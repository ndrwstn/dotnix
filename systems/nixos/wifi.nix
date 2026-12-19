{ pkgs, ... }:

{
  # The BCM4360 (wl) driver falls back to the world regulatory domain when
  # the link drops. On the world domain the home AP's 5 GHz channel is
  # NO_IR, so authentication frames are blocked until a passive scan hears
  # a beacon; that is the 10s "Authentication ... timed out" reconnect loop.
  # Pin the country so re-association is allowed immediately.
  boot.kernelParams = [ "cfg80211.ieee80211_regdom=US" ];

  networking.networkmanager.wifi = {
    # The legacy wl driver fails the MAC change used for scan randomization
    # ("do-change-link ... failure 23"), which coincides with scan failures
    # and link drops. Keep the permanent MAC for scans on this hardware.
    scanRandMacAddress = false;

    # Broadcom wl powersave is a known source of link drops.
    powersave = false;
  };

  # Broadcom wl cannot reliably re-authenticate on this 5 GHz AP after
  # NetworkManager deinitializes the interface. switch-to-configuration
  # restarts NetworkManager whenever its unit changes (any nixpkgs bump
  # changes the networkmanager store path), which can leave the laptop
  # offline and makes NetworkManager-wait-online fail the activation with
  # exit code 4. Keep both units running across switch activations; their
  # new definitions take effect on the next boot. To apply NetworkManager
  # changes immediately, restart it manually and recover wl if needed.
  systemd.services.NetworkManager.restartIfChanged = false;
  systemd.services."NetworkManager-wait-online".restartIfChanged = false;

  # Disabled 2026-12-19: NetworkManager connection profiles are retained
  # across generations, and this provisioning service is suspected to be
  # unreliable when existing retained profiles are present. Keep the
  # implementation intact for a future rework; re-enable only after verifying
  # its behavior against retained profiles.
  /*
    systemd.services.astn-wifi = {
    description = "Provision configured Wi-Fi NetworkManager profiles";
    after = [ "NetworkManager.service" "agenix.service" ];
    requires = [ "NetworkManager.service" ];
    wantedBy = [ "multi-user.target" ];

    path = with pkgs; [
      coreutils
      jq
      networkmanager
    ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      secretFile="/run/agenix/general"
      legacyConnectionId="astn-home-wifi"
      legacyConnectionUuid="0fbc99c6-070c-4f6a-9a2d-bdf9e59d7eaa"

      if [ ! -f "$secretFile" ]; then
        echo "Shared secret $secretFile not found; skipping Wi-Fi setup."
        exit 0
      fi

      networkCount="$(jq -r '.wifi.networks // [] | length' "$secretFile")"
      if [ "$networkCount" -eq 0 ]; then
        echo "No Wi-Fi networks configured in $secretFile; skipping Wi-Fi setup."
        exit 0
      fi

      is_desired_connection_id() {
        jq -e --arg id "$1" \
          '.wifi.networks // [] | any(.[]; .id == $id)' \
          "$secretFile" >/dev/null
      }

      if nmcli connection show "$legacyConnectionId" >/dev/null 2>&1; then
        echo "Removing legacy Wi-Fi connection $legacyConnectionId."
        nmcli connection delete "$legacyConnectionId"
      fi

      legacyUuidConnectionId="$(nmcli -g connection.id connection show "$legacyConnectionUuid" 2>/dev/null || true)"
      if [ -n "$legacyUuidConnectionId" ] && ! is_desired_connection_id "$legacyUuidConnectionId"; then
        echo "Removing legacy Wi-Fi connection UUID $legacyConnectionUuid."
        nmcli connection delete "$legacyConnectionUuid"
      fi

      jq -c '.wifi.networks // [] | .[]' "$secretFile" | while IFS= read -r network; do
        connectionId="$(printf '%s' "$network" | jq -r '.id // empty')"
        ssid="$(printf '%s' "$network" | jq -r '.ssid // empty')"
        psk="$(printf '%s' "$network" | jq -r '.psk // empty')"

        if [ -z "$connectionId" ] || [ -z "$ssid" ] || [ -z "$psk" ]; then
          echo "Skipping Wi-Fi network with missing id, ssid, or psk."
          continue
        fi

        if ! nmcli connection show "$connectionId" >/dev/null 2>&1; then
          nmcli connection add \
            type wifi \
            con-name "$connectionId" \
            ifname "*" \
            ssid "$ssid"
        fi

        nmcli connection modify "$connectionId" \
          connection.autoconnect yes \
          802-11-wireless.mode infrastructure \
          802-11-wireless.ssid "$ssid" \
          802-11-wireless-security.auth-alg open \
          802-11-wireless-security.key-mgmt wpa-psk \
          802-11-wireless-security.psk "$psk" \
          ipv4.method auto \
          ipv6.addr-gen-mode stable-privacy \
          ipv6.method auto
      done
    '';
    };
  */
}
