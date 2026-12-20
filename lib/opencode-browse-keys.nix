# Public SSH host keys shared by the OpenCode Browse sandbox routing and
# provisioning configuration.
{
  # Monaco's SSH daemon host key, used to verify sandbox-to-Monaco Browse MCP
  # connections and as an agenix recipient for Monaco-scoped secrets.
  monacoHost = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJSystV+gQ3/tiYxrk/Cmvr0WQBrz6UjA2cVwL8vxtgX";

  # Per-sandbox cloud-init/bootstrap host keys. These are the sandboxes'
  # persisted SSH host keys and their public agenix recipients.
  sandboxHosts = {
    epinephrine = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFL4PDjYBlJgB/2T08r00UXg5mIf4DuOPiVyV7GDQehr";
    aldosterone = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM9kIaRPsD/zUbGS2485mJ1mxj8gixJCah07XLW8TEU2";
    testosterone = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICCvQnxOQHUOIEmKfD2iIDukSoOdpky4Hqx5SNE1JbUY";
    vasopressin = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICO746ZeZmzRkib8tHviV1OTy7lYedG9umC6w+9UrhG5";
  };

  # Sandbox VLAN clients allowed to invoke the forced Browse MCP command on
  # Monaco.
  sandboxClientCidr = "10.1.50.0/24";
}
