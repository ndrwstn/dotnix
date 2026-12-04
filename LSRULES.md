# Little Snitch Rule Notes

This document is intentionally separate from the Nix configuration. Little
Snitch is a macOS application with its own configuration database, GUI, and
command-line tool; it is not currently managed by this flake.

## Context

The motivating problem was remote work on a Mac where Little Snitch displays a
connection alert on the remote machine. Over SSH, that alert cannot be clicked,
so the process appears blocked or suspended until someone interacts with the
GUI.

The key question researched was whether Little Snitch can be controlled from a
remote shell in a granular way, especially whether a pending popup can be
approved or denied from the command line.

## Bottom Line

Little Snitch does **not** expose a supported command-line/API mechanism to
approve or deny a specific pending popup.

The official `littlesnitch` command can read/write preferences, export/restore
the rule model, log traffic, capture traffic, and update rule groups. It does
not provide commands like:

- `approve`
- `deny`
- `answer-alert`
- `list-alerts`
- `allow-connection`
- `allow-once`

The practical remote options are therefore:

1. Temporarily toggle Silent Mode from SSH, if Terminal access is enabled.
2. Add persistent rules by exporting, editing, and restoring the Little Snitch
   configuration model.
3. Manage persistent rules through `.lsrules` rule-group subscriptions.
4. Use GUI scripting/VNC only if explicitly enabled, accepting the security
   trade-off.

## Official CLI Capabilities

The official Little Snitch CLI is named `littlesnitch`. It is shipped with
Little Snitch itself.

Documented Little Snitch 6 subcommands include:

- `list-preferences`
- `read-preference`
- `write-preference`
- `export-model`
- `restore-model`
- `debug-categories`
- `log`
- `log-traffic`
- `recrypt-config`
- `capture-traffic`
- `update-rule-groups`

Most useful subcommands require `sudo`, and many are disabled unless Little
Snitch's security setting **Allow access via Terminal** has been enabled in the
GUI first.

Useful checks on a Mac with Little Snitch installed:

```sh
sudo littlesnitch --help
sudo littlesnitch list-preferences
sudo littlesnitch read-preference activeSilentMode
```

## Remote Workaround: Toggle Silent Mode

If **Allow access via Terminal** has already been enabled in Little Snitch's
Security settings, a remote SSH session can toggle Silent Mode:

```sh
sudo littlesnitch write-preference activeSilentMode 1
sudo littlesnitch write-preference activeSilentMode 0
```

This is a blunt workaround. It behaves like temporarily allowing connections in
general, not like approving one specific pending popup. Use it only when the
temporary global allow behavior is acceptable.

Important implications:

- `activeSilentMode 1` means Silent Mode / Allow Connections.
- Connections not explicitly denied may be allowed while this is active.
- Toggling it back to `0` returns Little Snitch to its previous alert-style
  behavior.
- This does not create a clean, persistent, per-app rule for the blocked
  connection.

## Persistent Rules via Export/Edit/Restore

For persistent rules, the supported CLI-adjacent workflow is:

1. Export the current model.
2. Edit the JSON.
3. Restore the modified model.

Conceptually:

```sh
sudo littlesnitch export-model /tmp/littlesnitch-model.json
# edit /tmp/littlesnitch-model.json
sudo littlesnitch restore-model /tmp/littlesnitch-model.json
```

This can add or update rules, but it is not a live popup approval mechanism.
Pending alerts are not exposed as objects that can be answered one by one.

### Community Helper

The closest known community tool is:

- `mlevin2/little-snitch-rule-manager`

It automates the export/patch/restore flow and is especially useful for rules
targeting frequently changing binaries, such as Homebrew-installed tools whose
code-signing/hash requirements may change.

Treat it as a convenience wrapper around Little Snitch's model workflow, not as
a native alert-control API.

## `.lsrules` Files

`.lsrules` files are JSON files used for Little Snitch rule-group
subscriptions.

Important points:

- They define persistent rules or rule groups.
- They support actions such as `allow`, `deny`, and `ask`.
- They do **not** represent pending GUI alerts.
- They do **not** provide an `allow once` or transient popup decision.
- Little Snitch does not watch an arbitrary local directory for dropped
  `.lsrules` files.
- Rule groups are normally imported in the GUI or subscribed to by URL.

For managed environments, Objective Development recommends remote rule groups:
host a `.lsrules` JSON file on an HTTPS endpoint and subscribe clients to it.
Little Snitch can then update those rules automatically.

## GUI Scripting

Little Snitch intentionally ignores simulated keystrokes and mouse clicks by
default. This prevents malware from simply clicking through firewall prompts.

There is a Security setting named **Allow GUI Scripting access to Little
Snitch**. If enabled, tools using macOS Accessibility/AppleScript may be able to
interact with Little Snitch UI elements.

However, for SSH-only administration this is usually not practical:

- It requires an active GUI session.
- It usually requires VNC, Screen Sharing, or another remote desktop tool.
- Alert popups may not expose stable accessibility identifiers.
- Enabling GUI scripting weakens Little Snitch's anti-tamper model.

Known community example:

- `a-b/little-snitch-scripting`

That project demonstrates GUI scripting for profile switching. It does not
provide a robust headless CLI for approving individual connection alerts.

## Security Trade-offs

Enabling Terminal or GUI scripting access is powerful and should be treated as a
security exception.

### Allow access via Terminal

Pros:

- Enables useful remote administration.
- Allows Silent Mode toggling.
- Allows model export/restore workflows.

Cons:

- A malicious process with sufficient privileges could manipulate Little Snitch.
- Root-level compromise could disable, weaken, or rewrite firewall rules.

### Allow GUI Scripting access

Pros:

- Enables remote-control tools to interact with the Little Snitch UI.

Cons:

- Deliberately weakens protections against simulated clicks.
- More suitable for VNC/Screen Sharing than pure SSH.
- Potentially lets malicious automation approve prompts.

## Alternatives Considered

### macOS Application Firewall / `socketfilterfw`

Apple's built-in Application Firewall can be managed with `socketfilterfw`, but
it primarily controls inbound connections. It is not a replacement for Little
Snitch's per-application outbound filtering.

### `pfctl`

`pfctl` can manage packet-filter rules, but it does not provide Little
Snitch-style per-application outbound prompts.

### LuLu

LuLu is an open-source outbound firewall from Objective-See. It may be worth
evaluating if CLI-manageable outbound firewall behavior is more important than
Little Snitch's UI/workflow.

### `cli-snitch`

`cli-snitch`/`snitcher` is a terminal-native outbound firewall-style tool. It is
an alternative approach, not a way to control Little Snitch.

## Suggested Operational Playbook

For a new agent working on this problem:

1. Do **not** assume Little Snitch popups can be approved individually over SSH.
   Research found no supported CLI/API for that.
2. If the immediate issue is a blocked remote command, check whether **Allow
   access via Terminal** is enabled and consider the temporary Silent Mode
   toggle:

   ```sh
   sudo littlesnitch write-preference activeSilentMode 1
   sudo littlesnitch write-preference activeSilentMode 0
   ```

3. If the goal is a persistent allow/deny rule, use one of:
   - Little Snitch GUI rule creation.
   - `export-model` / edit JSON / `restore-model`.
   - A helper such as `little-snitch-rule-manager`.
   - A remote `.lsrules` rule-group subscription.
4. If considering GUI scripting, explicitly document the security trade-off and
   verify that an active GUI session exists.
5. Do not try to solve this with Nix unless the desired outcome is merely to
   document, install helper tooling, or manage generated files. The live Little
   Snitch configuration is application-managed.

## Key Sources

- Little Snitch 6 command-line overview:
  <https://help.obdev.at/littlesnitch6/cmd-overview>
- Little Snitch Security preferences:
  <https://help.obdev.at/littlesnitch6/pref-security>
- Little Snitch `.lsrules` file format:
  <https://help.obdev.at/littlesnitch6/adv-lsrules-file-format>
- Little Snitch enterprise deployment guidance:
  <https://help.obdev.at/littlesnitch6/adv-enterprise-deployment>
- Remote SSH workaround discussion:
  <https://apple.stackexchange.com/questions/472136/approve-little-snitch-alert-mode-popup-via-ssh>
- Community rule manager:
  <https://github.com/mlevin2/little-snitch-rule-manager>
- GUI scripting example:
  <https://github.com/a-b/little-snitch-scripting>

## Confidence

Confidence is high. The conclusion is based on Objective Development's official
documentation, the documented command list, the documented security model, and
community attempts to solve the same remote-administration problem.

Known gap: this repository has not tested a live Little Snitch installation on
Monaco for undocumented or experimental CLI subcommands. If needed, run
`sudo littlesnitch --help` on that host and compare it against the documented
command list above.
