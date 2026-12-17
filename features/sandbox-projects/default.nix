# Provision projects into a sandbox from the decrypted per-sandbox age secret.
#
# Each project is a bare repo at <path>/repo.git with one worktree per default
# branch (<path>/master, <path>/dev, ...) that exists upstream. Enrollment is
# explicit and create-only: it creates missing repos/worktrees (seeding
# origin/* tracking refs on initial clone), leaves existing checkouts alone,
# skips existing repos whose origin differs from the manifest, and reports
# incomplete worktrees/tracking or stale SSH overrides for explicit Git repair.
# Updates are left to explicit Git CLI commands.
#
# The agenix-decrypted sandbox bundle is the project and deploy-key authority.
# The service installs complete managed key generations under
# ~/.ssh/.sandbox-managed and publishes /run/sandbox/git-ssh-map atomically;
# the git-ssh wrapper selects the key for any parent repo or submodule from
# that map. The image bakes no per-sandbox data.
{ config, lib, pkgs, ... }:

let
  cfg = config.sandbox.provision;

  # Stable system path installed by environment.systemPackages below.
  gitSshCommand = "/run/current-system/sw/bin/git-ssh";

  # Versioned runtime map written by the service:
  # "user host port path keyfile" per line, "-" for absent user/port.
  sshMapFile = "/run/sandbox/git-ssh-map-v2";
  # Previous two-field map; read-only migration fallback for the new wrapper.
  legacySshMapFile = "/run/sandbox/git-ssh-map";

  gitSshWrapper = pkgs.writeShellApplication {
    name = "git-ssh";
    runtimeInputs = [ pkgs.openssh pkgs.coreutils pkgs.gawk ];
    text = ''
      set -euo pipefail
      for arg in "$@"; do
        if [ "$arg" = "-G" ]; then
          exec ssh "$@"
        fi
      done
      decode_git_sq() {
        local s="$1" out="" sq="'" bs="\\" marker=""
        marker="''${sq}''${bs}''${sq}''${sq}"
        if [[ "$s" != \'*\' ]]; then
          return 1
        fi
        s="''${s:1:''${#s}-2}"
        while [[ "$s" == *"$marker"* ]]; do
          out+="''${s%%"$marker"*}''${sq}"
          s="''${s#*"$marker"}"
        done
        out+="$s"
        printf '%s' "$out"
      }
      last=""
      for arg in "$@"; do last="$arg"; done
      case "$last" in
        *" '"*)
          quoted="''${last#* }"
          ;;
        *)
          echo "git-ssh: cannot parse repository path from '$last'" >&2
          exit 1
          ;;
      esac
      path=""
      if ! path=$(decode_git_sq "$quoted"); then
        echo "git-ssh: cannot parse repository path from '$last'" >&2
        exit 1
      fi
      if [ -z "$(printf '%s' "$path" | tr -d '/')" ]; then
        echo "git-ssh: empty repository path" >&2
        exit 1
      fi
      dest=""
      port=""
      skip=0
      expect_port=0
      for arg in "$@"; do
        if [ "$expect_port" -eq 1 ]; then
          port="$arg"
          expect_port=0
          continue
        fi
        if [ "$skip" -eq 1 ]; then
          skip=0
          continue
        fi
        case "$arg" in
          -p)
            expect_port=1
            ;;
          -p?*)
            port="''${arg#-p}"
            ;;
          -i|-o|-l|-F|-J|-c|-E|-S|-b|-w|-D|-I|-L|-m|-O|-Q|-R|-W|-e)
            skip=1
            ;;
          -*)
            ;;
          *)
            dest="$arg"
            break
            ;;
        esac
      done
      if [ -z "$dest" ]; then
        echo "git-ssh: cannot parse destination host" >&2
        exit 1
      fi
      user_part="-"
      case "$dest" in
        *@*)
          user_part="''${dest%%@*}"
          host_part="''${dest#*@}"
          ;;
        *)
          host_part="$dest"
          ;;
      esac
      if [ -z "$user_part" ] || [ -z "$host_part" ]; then
        echo "git-ssh: cannot parse destination user/host" >&2
        exit 1
      fi
      host_part=$(printf '%s' "$host_part" | tr '[:upper:]' '[:lower:]')
      case "$host_part" in
        \[*\])
          host_part="''${host_part#\[}"
          host_part="''${host_part%\]}"
          ;;
      esac
      if [ -n "$port" ]; then
        port_part="$port"
      else
        port_part="-"
      fi
      key_dir=${lib.escapeShellArg cfg.keyDir}
      v2_map=${lib.escapeShellArg sshMapFile}
      legacy_map=${lib.escapeShellArg legacySshMapFile}
      map=""
      if [ -r "$v2_map" ]; then
        map="$v2_map"
      elif [ -r "$legacy_map" ]; then
        map="$legacy_map"
      else
        echo "git-ssh: missing SSH key map" >&2
        exit 1
      fi
      old_host_part="$host_part"
      case "$old_host_part" in
        *:*)
          case "$old_host_part" in
            \[*\]) ;;
            *) old_host_part="[$old_host_part]" ;;
          esac
          ;;
      esac
      if [ "$port_part" != "-" ]; then
        old_host_part="$old_host_part:$port_part"
      fi
      old_path="''${path#/}"
      old_path="''${old_path%.git}"
      old_path_git="$old_path.git"
      key=$(AWK_USER="$user_part" AWK_HOST="$host_part" AWK_PORT="$port_part" AWK_PATH="$path" AWK_OLD="$old_host_part/$old_path" AWK_OLD_GIT="$old_host_part/$old_path_git" AWK_PATHONLY="$old_path" AWK_PATHONLY_GIT="$old_path_git" \
        awk '
          NF >= 5 && ENVIRON["AWK_USER"] == $1 && ENVIRON["AWK_HOST"] == $2 && ENVIRON["AWK_PORT"] == $3 && ENVIRON["AWK_PATH"] == $4 { print $5; exit }
          NF == 2 && (ENVIRON["AWK_OLD"] == $1 || ENVIRON["AWK_OLD_GIT"] == $1) { print $2; exit }
          NF == 2 && (ENVIRON["AWK_PATHONLY"] == $1 || ENVIRON["AWK_PATHONLY_GIT"] == $1) { print $2; exit }
        ' "$map")
      if [ -z "$key" ]; then
        echo "git-ssh: no deploy key for '$user_part@$host_part:$port_part/$path'" >&2
        exit 1
      fi
      exec ssh -i "$key_dir/$key" -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new "$@"
    '';
  };

  keyInstall = ''
    normalize_repo() {
      local repo="$1" user_part="-" host_part="" port_part="" path_part="" rest="" authority="" tail="" host_name="" maybe_user="" has_user=0 port_digits=""
      case "$repo" in
        ssh://*)
          case "$repo" in
            *%*) return 1 ;;
          esac
          rest="''${repo#ssh://}"
          case "$rest" in
            */*) ;;
            *) return 1 ;;
          esac
          authority="''${rest%%/*}"
          tail="''${rest#*/}"
          case "$authority" in
            *@*)
              user_part="''${authority%%@*}"
              host_part="''${authority#*@}"
              [ -n "$user_part" ] && [ "$user_part" != "-" ] || return 1
              ;;
            *)
              host_part="$authority"
              ;;
          esac
          case "$host_part" in
            \[*\]:*)
              port_part="''${host_part##*\]:}"
              host_name="''${host_part#\[}"
              host_name="''${host_name%%\]:*}"
              [ -n "$port_part" ] || return 1
              ;;
            \[*\])
              host_name="''${host_part#\[}"
              host_name="''${host_name%\]}"
              ;;
            *:*)
              host_name="''${host_part%%:*}"
              port_part="''${host_part#*:}"
              [ -n "$port_part" ] || return 1
              ;;
            *)
              host_name="$host_part"
              ;;
          esac
          if [ -z "$host_name" ]; then
            return 1
          fi
          host_part="$host_name"
          case "$tail" in
            '~'*) path_part="$tail" ;;
            *) path_part="/$tail" ;;
          esac
          ;;
        *://*)
          return 1
          ;;
        *)
          maybe_user="''${repo%%@*}"
          has_user=0
          case "$repo" in
            *@*)
              case "$maybe_user" in
                ""|*/*|*:*) ;;
                *)
                  user_part="$maybe_user"
                  has_user=1
                  ;;
              esac
              ;;
          esac
          if [ "$has_user" -eq 1 ]; then
            rest="''${repo#*@}"
            [ "$user_part" != "-" ] || return 1
          else
            rest="$repo"
            user_part="-"
          fi
          case "$rest" in
            \[*\]:*)
              host_name="''${rest#\[}"
              host_name="''${host_name%%\]:*}"
              path_part="''${rest#*\]:}"
              host_part="$host_name"
              ;;
            *:*)
              host_part="''${rest%%:*}"
              path_part="''${rest#*:}"
              ;;
            *)
              return 1
              ;;
          esac
          [ -n "$host_part" ] || return 1
          ;;
      esac
      host_part=$(printf '%s' "$host_part" | tr '[:upper:]' '[:lower:]')
      if [ "$user_part" != "-" ]; then
        case "$user_part" in
          ""|*[[:space:]]*|*/*|*@*|*[[:cntrl:]]*) return 1 ;;
        esac
      fi
      case "$host_part" in
        ""|*[[:space:]]*|*/*|*@*|*\[*|*\]*|*[[:cntrl:]]*) return 1 ;;
      esac
      if [ -n "$port_part" ]; then
        case "$port_part" in
          *[!0-9]*) return 1 ;;
        esac
        port_digits="$port_part"
        while [ "''${port_digits#0}" != "$port_digits" ]; do
          port_digits="''${port_digits#0}"
        done
        if [ -z "$port_digits" ] || [ "''${#port_digits}" -gt 5 ]; then
          return 1
        fi
        if [ "''${#port_digits}" -eq 5 ] && [ "$port_digits" -gt 65535 ]; then
          return 1
        fi
      else
        port_part="-"
      fi
      if [ -z "$path_part" ]; then
        return 1
      fi
      case "$path_part" in
        *[[:space:]]*|*[[:cntrl:]]*) return 1 ;;
      esac
      if [ -z "$(printf '%s' "$path_part" | tr -d '/')" ]; then
        return 1
      fi
      printf '%s %s %s %s\n' "$user_part" "$host_part" "$port_part" "$path_part"
    }

    managed_root="$keydir/.sandbox-managed"
    generations="$managed_root/generations"
    if [ -L "$managed_root" ] || { [ -e "$managed_root" ] && [ ! -d "$managed_root" ]; }; then
      echo "sandbox-projects: refusing unexpected managed key path" >&2
      exit 1
    fi
    if [ -L "$generations" ] || { [ -e "$generations" ] && [ ! -d "$generations" ]; }; then
      echo "sandbox-projects: refusing unexpected managed generations path" >&2
      exit 1
    fi
    mkdir -p "$managed_root" "$generations"
    chmod 700 "$managed_root" "$generations"

    managed_file=${lib.escapeShellArg cfg.managedKeysFile}
    old_gen_dir=""
    if [ -r "$managed_file" ]; then
      old_gen_content=$(cat "$managed_file" 2>/dev/null || true)
      case "$old_gen_content" in
        "$generations"/gen.*)
          if [ ! -L "$old_gen_content" ] \
            && [ "$(dirname "$old_gen_content")" = "$generations" ]; then
            old_gen_dir="$old_gen_content"
          fi
          ;;
      esac
    fi

    # The live map can be newer than the persistent pointer after an
    # interrupted publish; use the versioned map, then legacy map, to identify
    # generations still in use.
    live_map=""
    if [ -r "$map" ]; then
      live_map="$map"
    elif [ -r "$legacy_map" ]; then
      live_map="$legacy_map"
    fi
    declare -A previous_gens=()
    if [ -n "$live_map" ]; then
      while read -r map_user map_host map_port map_path map_key_path map_extra; do
        [ -z "$map_extra" ] || continue
        if [ -z "$map_key_path" ]; then
          if [ -n "$map_host" ] && [ -z "$map_port" ] && [ -z "$map_path" ]; then
            map_key_path="$map_host"
          else
            continue
          fi
        fi
        [ -n "$map_key_path" ] || continue
        case "$map_key_path" in
          .sandbox-managed/generations/gen.*/*)
            gen_rest="''${map_key_path#.sandbox-managed/generations/}"
            gen_ref="''${gen_rest%%/*}"
            key_tail="''${gen_rest#*/}"
            case "$gen_ref" in
              ""|*/*) continue ;;
            esac
            case "$key_tail" in
              ""|*/*) continue ;;
            esac
            if [ ! -L "$generations/$gen_ref" ] && [ -d "$generations/$gen_ref" ]; then
              previous_gens["$gen_ref"]=1
            fi
            ;;
        esac
      done < "$live_map"
    fi
    if [ -z "$live_map" ] && [ -n "$old_gen_dir" ]; then
      previous_gens["$(basename "$old_gen_dir")"]=1
    fi

    gen=$(mktemp -d "$generations/gen.XXXXXX")
    gen_name=$(basename "$gen")
    gen_published=0
    cleanup() {
      if [ "$gen_published" -ne 1 ]; then
        rm -rf "$gen"
      fi
      rm -f "$snapshot"
    }
    trap cleanup EXIT
    declare -A seen_repo_keys=()
    map_stage="$gen/git-ssh-map"
    : > "$map_stage"
    legacy_matches=""
    new_keys=""

    while IFS= read -r -d "" name; do
      generic="''${name#"$host"-}"
      case "$generic" in
        ""|.|..|*[!A-Za-z0-9._-]*)
          echo "sandbox-projects: invalid deploy key filename for '$name'" >&2
          exit 1
          ;;
        config|known_hosts|known_hosts.old|authorized_keys|authorized_keys2|environment|rc|id_*)
          echo "sandbox-projects: refusing reserved SSH filename '$generic'" >&2
          exit 1
          ;;
      esac
      if [ -e "$gen/$generic" ]; then
        echo "sandbox-projects: duplicate deploy key filename '$generic'" >&2
        exit 1
      fi
      jq -er --arg key "$name" \
        '.deploy_keys[$key].private_key | select(type == "string")' "$secret" > "$gen/$generic"
      chmod 600 "$gen/$generic"
      staged_pub=""
      if ! staged_pub=$(${pkgs.openssh}/bin/ssh-keygen -y -P "" -f "$gen/$generic" 2>/dev/null); then
        echo "sandbox-projects: invalid private key for deploy key '$name'" >&2
        exit 1
      fi
      staged_material=$(printf '%s\n' "$staged_pub" | cut -d ' ' -f 1,2)
      # Adopt only legacy top-level key files whose key type and public key
      # material match the staged key (ignoring comments). Nonmatching files
      # are untouched.
      legacy="$keydir/$generic"
      if [ -f "$legacy" ] && [ ! -L "$legacy" ]; then
        legacy_pub=""
        if legacy_pub=$(${pkgs.openssh}/bin/ssh-keygen -y -P "" -f "$legacy" 2>/dev/null); then
          legacy_material=$(printf '%s\n' "$legacy_pub" | cut -d ' ' -f 1,2)
          if [ "$legacy_material" = "$staged_material" ]; then
            legacy_matches="$legacy_matches $generic"
          fi
        fi
      fi
      repo=$(jq -r --arg key "$name" '.deploy_keys[$key].repo // empty' "$secret")
      if ! map_key=$(normalize_repo "$repo"); then
        echo "sandbox-projects: invalid repository URL for deploy key '$name'" >&2
        exit 1
      fi
      if [ -n "''${seen_repo_keys[$map_key]+set}" ]; then
        echo "sandbox-projects: duplicate deploy key repository mapping for '$name'" >&2
        exit 1
      fi
      seen_repo_keys["$map_key"]="1"
      new_keys="$new_keys $generic"
      printf '%s %s\n' "$map_key" ".sandbox-managed/generations/$gen_name/$generic" >> "$map_stage"
    done < <(jq -j '.deploy_keys | keys[] | . + "\u0000"' "$secret")

    map_tmp="$map.tmp"

    # Publication begins here. Retain the staged generation even if a signal
    # arrives around the map rename; unreferenced generations are pruned on a
    # later successful run rather than by this process.
    gen_published=1
    cp "$map_stage" "$map_tmp"
    if ! mv -f "$map_tmp" "$map"; then
      echo "sandbox-projects: failed to publish SSH key map" >&2
      exit 1
    fi

    printf '%s\n' "$gen" > "$managed_file.tmp"
    chmod 600 "$managed_file.tmp"
    if ! mv -f "$managed_file.tmp" "$managed_file"; then
      echo "sandbox-projects: failed to record active key generation" >&2
      exit 1
    fi

    for generic in $legacy_matches; do
      rm -f "$keydir/$generic" || true
    done

    # Retain only the previously active generation for in-flight SSH, and only
    # key files whose names still exist in the new bundle. Removing a key from
    # the bundle retires it from the map but does not revoke it upstream.
    for old_dir in "$generations"/gen.*; do
      if [ -L "$old_dir" ]; then
        rm -f "$old_dir" || true
        continue
      fi
      [ -d "$old_dir" ] || continue
      if [ "$old_dir" = "$gen" ]; then
        continue
      fi
      old_name=$(basename "$old_dir")
      if [ -n "''${previous_gens[$old_name]+set}" ]; then
        for entry in "$old_dir"/* "$old_dir"/.[!.]* "$old_dir"/..?*; do
          [ -e "$entry" ] || [ -L "$entry" ] || continue
          name=$(basename "$entry")
          case " $new_keys " in
            *" $name "*) ;;
            *) rm -rf "$entry" || true ;;
          esac
        done
        keep_old=0
        for entry in "$old_dir"/* "$old_dir"/.[!.]* "$old_dir"/..?*; do
          [ -e "$entry" ] || [ -L "$entry" ] || continue
          keep_old=1
          break
        done
        if [ "$keep_old" -eq 1 ]; then
          continue
        fi
      fi
      rm -rf "$old_dir" || true
    done
  '';

  enrollScript = pkgs.writeShellScript "sandbox-projects-enroll" ''
    set -eu
    umask 077
    export GIT_TERMINAL_PROMPT=0
    status_file=${lib.escapeShellArg cfg.statusFile}
    printf 'in-progress\n' > "$status_file"
    failure_count=0
    record_failure() {
      failure_count=$((failure_count + 1))
      printf '%s\n' "$1" >> "$status_file"
    }
    host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
    host=$(printf '%s' "$host" | cut -d. -f1)
    shq() {
      printf '%q' "$1"
    }
    run_git() {
      ${pkgs.coreutils}/bin/timeout 60 ${pkgs.git}/bin/git "$@"
    }

    secret_source=${lib.escapeShellArg cfg.secretFile}
    if [ ! -r "$secret_source" ]; then
      record_failure "missing decrypted sandbox secret for $host"
      echo "sandbox-projects-enroll: missing sandbox secret for host '$host'" >&2
      exit 1
    fi
    runtime_dir=$(dirname -- "$status_file")
    snapshot=$(mktemp "$runtime_dir/.projects-enroll.XXXXXX")
    chmod 600 "$snapshot"
    trap 'rm -f "$snapshot"' EXIT
    if ! jq -e -s --arg host "$host" '
      if length == 1 and
         (.[0] | type == "object") and
         (.[0] |
           (.name == $host) and
           (.projects | type == "array") and
           all(.projects[];
             ((.name | type == "string") and ((.name | contains("\u0000")) | not)) and
             ((.repo | type == "string") and ((.repo | contains("\u0000")) | not)) and
             ((.path | type == "string") and ((.path | contains("\u0000")) | not)) and
             ((if .branches == null then ["master", "dev"] else .branches end) |
               (type == "array") and
               all(.[];
                 (type == "string") and
                 (length > 0) and
                 ((contains("\u0000")) | not)))
           ))
      then (.[0] | {name, projects: [.projects[] | {name, repo, path, branches}]})
      else error("invalid project manifest")
      end
    ' "$secret_source" > "$snapshot" 2>/dev/null; then
      record_failure "invalid project manifest for $host"
      echo "sandbox-projects-enroll: invalid project manifest for host '$host'" >&2
      exit 1
    fi
    secret="$snapshot"
    git_ssh=${lib.escapeShellArg gitSshCommand}

    path_inside() {
      local child="$1"
      local parent="$2"
      [ "$child" != "$parent" ] || return 1
      case "$child" in
        "$parent"/*) return 0 ;;
      esac
      return 1
    }

    declare -a reserved_paths=()
    declare -a reserved_kinds=()
    declare -a reserved_labels=()

    reserve_destination() {
      local kind="$1"
      local label="$2"
      local dest="$3"
      local resolved=""
      local i="" existing="" ancestor_kind="" desc_kind=""
      case "$dest" in
        /projects/*) ;;
        *)
          echo "sandbox-projects-enroll: invalid $label for $project_name: must be under /projects" >&2
          record_failure "invalid $label for $project_name; must resolve under /projects"
          return 1
          ;;
      esac
      resolved=$(realpath -m -- "$dest" 2>/dev/null || true)
      case "$resolved" in
        /projects/*) ;;
        *)
          echo "sandbox-projects-enroll: invalid $label for $project_name: resolves outside /projects" >&2
          record_failure "invalid $label for $project_name; must resolve under /projects"
          return 1
          ;;
      esac
      for i in "''${!reserved_paths[@]}"; do
        existing="''${reserved_paths[$i]}"
        if [ "$resolved" = "$existing" ]; then
          echo "sandbox-projects-enroll: duplicate $label for $project_name: collides with ''${reserved_labels[$i]}" >&2
          record_failure "duplicate $label for $project_name"
          return 1
        fi
        if path_inside "$resolved" "$existing"; then
          ancestor_kind="''${reserved_kinds[$i]}"
          desc_kind="$kind"
        elif path_inside "$existing" "$resolved"; then
          ancestor_kind="$kind"
          desc_kind="''${reserved_kinds[$i]}"
        else
          continue
        fi
        if [ "$ancestor_kind" = "project" ] && [ "$desc_kind" = "checkout" ]; then
          continue
        fi
        echo "sandbox-projects-enroll: nested $label for $project_name: collides with ''${reserved_labels[$i]}" >&2
        record_failure "nested $label for $project_name: collides with ''${reserved_labels[$i]}"
        return 1
      done
      reserved_paths+=("$resolved")
      reserved_kinds+=("$kind")
      reserved_labels+=("$label")
      return 0
    }

    validate_existing_repo() {
      local candidate="$1"
      local canonical="" git_dir="" is_bare=""
      if [ ! -e "$candidate" ] && [ ! -L "$candidate" ]; then
        return 0
      fi
      if [ -L "$candidate" ] || [ ! -d "$candidate" ]; then
        echo "sandbox-projects-enroll: invalid existing repository path for $project_name" >&2
        record_failure "invalid existing repository path for $project_name"
        return 1
      fi
      canonical=$(realpath -m -- "$candidate" 2>/dev/null || true)
      is_bare=$(run_git --git-dir="$candidate" rev-parse --is-bare-repository 2>/dev/null || true)
      if [ "$is_bare" != "true" ]; then
        echo "sandbox-projects-enroll: existing repository path for $project_name is not a bare repository" >&2
        record_failure "invalid bare repository for $project_name"
        return 1
      fi
      git_dir=$(run_git --git-dir="$candidate" rev-parse --absolute-git-dir 2>/dev/null || true)
      git_dir=$(readlink -f "$git_dir" 2>/dev/null || true)
      if [ -z "$canonical" ] || [ -z "$git_dir" ] || [ "$git_dir" != "$canonical" ]; then
        echo "sandbox-projects-enroll: existing repository for $project_name does not resolve to its expected path" >&2
        record_failure "invalid bare repository for $project_name"
        return 1
      fi
      return 0
    }

    # Validate branch names and every checkout destination before any write.
    while IFS= read -r project_json; do
      project_name=$(printf '%s' "$project_json" | jq -r '.name')
      project_root=$(printf '%s' "$project_json" | jq -r '.path')
      while IFS= read -r -d "" branch; do
        if ! run_git check-ref-format --branch "$branch" >/dev/null 2>&1; then
          echo "sandbox-projects-enroll: invalid branch name for $project_name" >&2
          record_failure "invalid branch name for $project_name"
          exit 1
        fi
      done < <(printf '%s' "$project_json" | jq -j '((if .branches == null then ["master", "dev"] else .branches end)[]) | . + "\u0000"')
      reserve_destination "project" "project path" "$project_root" || exit 1
      reserve_destination "checkout" "bare repository path" "$project_root/repo.git" || exit 1
      validate_existing_repo "$project_root/repo.git" || exit 1
      while IFS= read -r -d "" branch; do
        reserve_destination "checkout" "worktree path for $branch" "$project_root/$branch" || exit 1
      done < <(printf '%s' "$project_json" | jq -j '((if .branches == null then ["master", "dev"] else .branches end)[]) | . + "\u0000"')
    done < <(jq -c '.projects[]' "$secret")

    submodules_complete() {
      local dir="$1" status=""
      status=$(run_git -C "$dir" submodule status --recursive 2>/dev/null) || return 1
      if [ -n "$status" ]; then
        printf '%s\n' "$status" | while IFS= read -r line; do
          case "$line" in
            " "*) ;;
            *) exit 1 ;;
          esac
        done || return 1
      fi
      return 0
    }

    check_branch_tracking() {
      local branch="$1"
      local expected="origin/$branch"
      local expected_ref="refs/remotes/$expected"
      local upstream_ref=""
      local has_origin_ref=0
      local q_repo="" q_branch="" q_set_upstream=""
      local repair="" repair_fetch=""
      q_repo=$(shq "$repo_dir")
      q_branch=$(shq "$branch")
      q_set_upstream=$(shq "--set-upstream-to=$expected_ref")
      repair="git -C $q_repo branch $q_set_upstream $q_branch"
      repair_fetch="git -C $q_repo fetch origin && $repair"
      upstream_ref=$(run_git -C "$repo_dir" rev-parse --symbolic-full-name "$branch@{upstream}" 2>/dev/null || true)
      if run_git -C "$repo_dir" show-ref --verify --quiet "$expected_ref"; then
        has_origin_ref=1
      fi
      if [ "$upstream_ref" = "$expected_ref" ] && [ "$has_origin_ref" -eq 1 ]; then
        return 0
      fi
      if [ -n "$upstream_ref" ] && [ "$upstream_ref" != "$expected_ref" ]; then
        if [ "$has_origin_ref" -eq 1 ]; then
          echo "sandbox-projects-enroll: upstream for $project_name:$branch is '$upstream_ref', expected '$expected_ref'; run: $repair" >&2
          record_failure "upstream mismatch for $project_name:$branch; expected $expected; repair: $repair"
        else
          echo "sandbox-projects-enroll: upstream for $project_name:$branch is '$upstream_ref', expected '$expected_ref', and $expected_ref is missing; run: $repair_fetch" >&2
          record_failure "upstream mismatch for $project_name:$branch; expected $expected; repair: $repair_fetch"
        fi
      elif [ "$has_origin_ref" -eq 1 ]; then
        echo "sandbox-projects-enroll: missing upstream for $project_name:$branch; run: $repair" >&2
        record_failure "missing upstream for $project_name:$branch; repair: $repair"
      else
        echo "sandbox-projects-enroll: missing $expected tracking ref for $project_name; run: $repair_fetch" >&2
        record_failure "missing $expected tracking ref for $project_name; repair: $repair_fetch"
      fi
    }

    check_existing_worktree() {
      local branch="$1"
      local wt="$project_root/$branch"
      local expected_common="" wt_common=""
      local expected_head="refs/heads/$branch" head_ref=""
      local q_wt="" q_branch=""
      q_wt=$(shq "$wt")
      q_branch=$(shq "$branch")
      expected_common=$(readlink -f "$repo_dir" 2>/dev/null || true)
      wt_common=$(run_git -C "$wt" rev-parse --git-common-dir 2>/dev/null || true)
      case "$wt_common" in
        "") ;;
        /*) ;;
        *) wt_common="$wt/$wt_common" ;;
      esac
      wt_common=$(readlink -f "$wt_common" 2>/dev/null || true)
      if [ -z "$wt_common" ] || [ "$wt_common" != "$expected_common" ]; then
        echo "sandbox-projects-enroll: worktree $project_name:$branch uses git common dir '$wt_common', expected '$expected_common'; repair or replace the checkout explicitly" >&2
        record_failure "worktree $project_name:$branch does not belong to $repo_dir; repair or replace the checkout explicitly"
        return 0
      fi
      head_ref=$(run_git -C "$wt" symbolic-ref --quiet HEAD 2>/dev/null || true)
      if [ "$head_ref" != "$expected_head" ]; then
        if [ -n "$head_ref" ]; then
          echo "sandbox-projects-enroll: worktree $project_name:$branch is on '$head_ref', expected '$expected_head'; run: git -C $q_wt switch $q_branch" >&2
          record_failure "worktree $project_name:$branch is on $head_ref, expected $expected_head; repair: git -C $q_wt switch $q_branch"
        else
          echo "sandbox-projects-enroll: worktree $project_name:$branch has a detached HEAD, expected '$expected_head'; run: git -C $q_wt switch $q_branch" >&2
          record_failure "worktree $project_name:$branch has a detached HEAD, expected $expected_head; repair: git -C $q_wt switch $q_branch"
        fi
        return 0
      fi
      if ! submodules_complete "$wt"; then
        echo "sandbox-projects-enroll: incomplete worktree for $project_name:$branch; run: git -C $q_wt submodule update --init --recursive" >&2
        record_failure "incomplete worktree for $project_name:$branch; repair: git -C $q_wt submodule update --init --recursive"
      fi
      check_branch_tracking "$branch"
    }

    seed_tracking_refs() {
      local refs="" fullref="" ref=""
      if ! refs=$(run_git -C "$repo_dir" for-each-ref --format='%(refname)' refs/heads); then
        echo "sandbox-projects-enroll: could not list branches for $project_name" >&2
        record_failure "could not list branches for $project_name"
        return 0
      fi
      while IFS= read -r fullref; do
        [ -n "$fullref" ] || continue
        case "$fullref" in
          refs/heads/*)
            ref="''${fullref#refs/heads/}"
            ;;
          *)
            continue
            ;;
        esac
        if ! run_git -C "$repo_dir" update-ref "refs/remotes/origin/$ref" "$fullref"; then
          echo "sandbox-projects-enroll: could not seed origin/$ref tracking ref for $project_name" >&2
          record_failure "could not seed origin/$ref tracking ref for $project_name"
        fi
      done <<< "$refs"
    }

    check_repo_ssh_command() {
      local existing=""
      local q_repo="" q_git_ssh=""
      q_repo=$(shq "$repo_dir")
      q_git_ssh=$(shq "$git_ssh")
      existing=$(run_git -C "$repo_dir" config --get core.sshCommand 2>/dev/null || true)
      if [ -n "$existing" ] && [ "$existing" != "$git_ssh" ]; then
        echo "sandbox-projects-enroll: $project_name has stale core.sshCommand '$existing'; run: git -C $q_repo config core.sshCommand $q_git_ssh" >&2
        record_failure "stale core.sshCommand for $project_name; repair: git -C $q_repo config core.sshCommand $q_git_ssh"
      fi
    }

    create_branch() {
      local branch="$1"
      local wt="$project_root/$branch"
      local q_wt="" q_branch=""
      q_wt=$(shq "$wt")
      q_branch=$(shq "$branch")
      if [ -e "$wt/.git" ]; then
        check_existing_worktree "$branch"
        return 0
      fi
      if [ ! -d "$repo_dir" ]; then
        return 0
      fi
      if run_git -C "$repo_dir" show-ref --verify --quiet "refs/heads/$branch"; then
        if ! run_git -C "$repo_dir" worktree add "$wt" "$branch"; then
          echo "sandbox-projects-enroll: worktree add failed for $project_name:$branch" >&2
          record_failure "worktree add failed for $project_name:$branch"
          return 0
        fi
      elif run_git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
        if ! run_git -C "$repo_dir" worktree add -b "$branch" "$wt" "origin/$branch"; then
          echo "sandbox-projects-enroll: worktree add failed for $project_name:$branch" >&2
          record_failure "worktree add failed for $project_name:$branch"
          return 0
        fi
      else
        echo "sandbox-projects-enroll: branch $branch not found for $project_name; skipping" >&2
        return 0
      fi
      if [ -e "$wt/.git" ]; then
        if [ -z "$(run_git -C "$repo_dir" config --get "branch.$branch.remote" 2>/dev/null || true)" ] \
          && run_git -C "$repo_dir" show-ref --verify --quiet "refs/remotes/origin/$branch"; then
          if ! run_git -C "$repo_dir" branch --set-upstream-to="origin/$branch" "$branch"; then
            echo "sandbox-projects-enroll: could not set upstream for $project_name:$branch" >&2
            record_failure "could not set upstream for $project_name:$branch"
          fi
        fi
        check_branch_tracking "$branch"
        if ! run_git -C "$wt" submodule update --init --recursive; then
          echo "sandbox-projects-enroll: submodule update failed for $project_name:$branch" >&2
          record_failure "submodule update failed for $project_name:$branch"
        elif ! submodules_complete "$wt"; then
          echo "sandbox-projects-enroll: incomplete worktree for $project_name:$branch; run: git -C $q_wt submodule update --init --recursive" >&2
          record_failure "incomplete worktree for $project_name:$branch; repair: git -C $q_wt submodule update --init --recursive"
        fi
      fi
    }

    while IFS= read -r project_json; do
      project_name=$(printf '%s' "$project_json" | jq -r '.name')
      project_repo=$(printf '%s' "$project_json" | jq -r '.repo')
      project_root=$(printf '%s' "$project_json" | jq -r '.path')
      repo_dir="$project_root/repo.git"
      newly_cloned=0

      if [ ! -d "$repo_dir" ]; then
        echo "sandbox-projects-enroll: cloning bare $project_name"
        if GIT_SSH_COMMAND="$git_ssh" \
          run_git clone --bare "$project_repo" "$repo_dir"; then
          newly_cloned=1
        else
          echo "sandbox-projects-enroll: bare clone failed for $project_name" >&2
          record_failure "bare clone failed for $project_name"
        fi
      fi

      validate_existing_repo "$repo_dir" || continue
      if [ -d "$repo_dir" ]; then
        if [ "$newly_cloned" -eq 1 ]; then
          if ! run_git -C "$repo_dir" config core.sshCommand "$git_ssh"; then
            record_failure "could not configure core.sshCommand for $project_name"
          fi
          if ! run_git -C "$repo_dir" config --replace-all remote.origin.fetch \
            '+refs/heads/*:refs/remotes/origin/*'; then
            record_failure "could not configure fetch refspec for $project_name"
          fi
          seed_tracking_refs
        else
          origin_total=0
          origin_matching=0
          while IFS= read -r -d "" origin_url; do
            origin_total=$((origin_total + 1))
            if [ -n "$origin_url" ] && [ "$origin_url" = "$project_repo" ]; then
              origin_matching=$((origin_matching + 1))
            fi
          done < <(run_git -C "$repo_dir" config --local --null --get-all remote.origin.url 2>/dev/null || true)
          if [ "$origin_total" -ne 1 ] || [ "$origin_matching" -ne 1 ]; then
            echo "sandbox-projects-enroll: origin mismatch for $project_name: expected exactly one nonempty local remote.origin.url matching the manifest" >&2
            record_failure "origin mismatch for $project_name"
            continue
          fi
          check_repo_ssh_command
        fi
        while IFS= read -r -d "" branch; do
          [ -n "$branch" ] || continue
          create_branch "$branch"
        done < <(printf '%s' "$project_json" | jq -j '((if .branches == null then ["master", "dev"] else .branches end)[]) | . + "\u0000"')
      else
        record_failure "missing repository for $project_name"
      fi
    done < <(jq -c '.projects[]' "$secret")

    if [ "$failure_count" -gt 0 ]; then
      echo "sandbox-projects-enroll: completed with errors; see $status_file" >&2
      exit 1
    fi
    printf 'ok\n' > "$status_file"
  '';

in
{
  options.sandbox.provision = {
    enable = lib.mkEnableOption "provision projects by CloudInit hostname";

    user = lib.mkOption {
      type = lib.types.str;
      default = "austin";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "projects";
    };

    keyDir = lib.mkOption {
      type = lib.types.str;
      default = "/home/austin/.ssh";
    };

    hostnameFile = lib.mkOption {
      type = lib.types.str;
      default = "/proc/sys/kernel/hostname";
    };

    secretFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/agenix/opencode-sandbox";
      description = "Decrypted sandbox bundle path provided by agenix (containing name, projects, and deploy keys).";
    };

    secretSourceFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Encrypted age source file; changes trigger a reinstall of managed deploy keys.";
    };

    statusFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/sandbox/projects-status";
      description = "Runtime status file recording enrollment progress/failures; starts as 'in-progress' and becomes 'ok' only on full success.";
    };

    managedKeysFile = lib.mkOption {
      type = lib.types.str;
      default = "/persist/sandbox/managed-keys";
      description = "Persistent pointer to the active managed deploy-key generation under the SSH key directory.";
    };
  };

  config = lib.mkIf cfg.enable {
    # Keep the runtime map/status directory independent of the installer's
    # service lifecycle so a rejected restart cannot remove the active map.
    systemd.tmpfiles.rules = [
      "d /run/sandbox 0755 ${cfg.user} ${cfg.group} -"
    ];

    assertions = [
      {
        assertion = lib.hasPrefix "/run/agenix/" cfg.secretFile;
        message = "sandbox.provision.secretFile must be the decrypted agenix secret path under /run/agenix.";
      }
      {
        assertion = lib.hasPrefix "/persist/sandbox/" cfg.managedKeysFile;
        message = "sandbox.provision.managedKeysFile must be under /persist/sandbox.";
      }
    ];

    systemd.services.sandbox-projects = {
      description = "Install sandbox credentials and managed SSH deploy keys";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" "cloud-final.service" ];
      wants = [ "network-online.target" "cloud-final.service" ];
      restartTriggers =
        lib.optional (cfg.secretSourceFile != null) cfg.secretSourceFile;
      path = [ pkgs.coreutils pkgs.jq pkgs.openssh gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
      };
      script = ''
        set -eu
        umask 077
        keydir=${lib.escapeShellArg cfg.keyDir}
        host=$(cat ${lib.escapeShellArg cfg.hostnameFile})
        host=$(printf '%s' "$host" | cut -d. -f1)
        map=${lib.escapeShellArg sshMapFile}
        legacy_map=${lib.escapeShellArg legacySshMapFile}
        secret_source=${lib.escapeShellArg cfg.secretFile}
        if [ ! -r "$secret_source" ]; then
          echo "sandbox-projects: decrypted sandbox secret is not available at '$secret_source'" >&2
          exit 1
        fi
        runtime_dir=$(dirname -- "$map")
        snapshot=$(mktemp "$runtime_dir/.sandbox-secret.XXXXXX")
        chmod 600 "$snapshot"
        trap 'rm -f "$snapshot"' EXIT
        if ! jq -e -s --arg host "$host" '
          if length == 1 and
             (.[0] | type == "object") and
             (.[0] |
               (.name == $host) and
               (.deploy_keys | type == "object") and
               (.deploy_keys | keys | all(.[];
                 (type == "string") and
                 (length > 0) and
                 ((contains("\u0000")) | not))) and
               all(.deploy_keys[];
                 (.private_key | type == "string" and length > 0) and
                 (.repo | type == "string" and length > 0) and
                 ((.repo | contains("\u0000")) | not)) and
               (.projects | type == "array"))
          then (.[0] | {
            name,
            deploy_keys: (.deploy_keys | with_entries(.value = {
              repo: .value.repo,
              private_key: .value.private_key
            }))
          })
          else error("invalid credentials")
          end
        ' "$secret_source" > "$snapshot" 2>/dev/null; then
          echo "sandbox-projects: invalid credentials for host '$host'" >&2
          exit 1
        fi
        secret="$snapshot"
        mkdir -p "$keydir"

        ${keyInstall}
      '';
    };

    systemd.services.sandbox-projects-enroll = {
      description = "Create missing sandbox project repositories and worktrees";
      after = [ "network-online.target" "sandbox-projects.service" ];
      wants = [ "network-online.target" "sandbox-projects.service" ];
      path = [ pkgs.git pkgs.openssh pkgs.coreutils pkgs.gawk pkgs.gnused pkgs.jq gitSshWrapper ];
      serviceConfig = {
        Type = "oneshot";
        User = cfg.user;
        Group = cfg.group;
        WorkingDirectory = "/projects";
        # Enrollment may run many bounded Git operations; leave enough budget
        # for the batch while the status file remains in-progress on interruption.
        TimeoutStartSec = "1h";
      };
      script = "exec ${enrollScript}";
    };

    # Stable path for core.sshCommand in the Home Manager git settings and for
    # the OpenCode config clone.
    environment.systemPackages = [ gitSshWrapper ];
  };
}
