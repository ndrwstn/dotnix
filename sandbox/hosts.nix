# Sandbox provisioning registry, keyed by the hostname CloudInit assigns.
#
# The deploy-key names here are generic (no host prefix). At boot the
# provisioning service strips "<hostname>-" from the names in the decrypted
# secret and installs the matching files under the sandbox user's ~/.ssh.
#
# VMID/MAC/IP/DNS live in sandbox/inventory.jsonc; this file is the source of
# truth for what a given hostname clones.
{
  epinephrine = {
    projects = [
      {
        name = "nix";
        repo = "git@github.com:ndrwstn/dotnix.git";
        path = "/projects/nix";
        key = "github-nix";
      }
      {
        name = "opencode";
        repo = "git@gitea.impetuo.us:austin/opencode-config.git";
        path = "/projects/opencode";
        key = "gitea-opencode";
        submoduleKeys = {
          ".opencode/skills/model-review" = "gitea-opencode-skill-model-review";
          "extras/skills/day-recap" = "gitea-opencode-skill-day-recap";
          "extras/skills/ha-dashboard-lookup" = "gitea-opencode-skill-ha-dashboard-lookup";
          "extras/skills/ha-entity-lookup" = "gitea-opencode-skill-ha-entity-lookup";
          "skills/upgrade-k8s" = "gitea-opencode-skill-upgrade-k8s";
        };
      }
      {
        name = "impetuous";
        repo = "git@github.com:ndrwstn/khc-production.git";
        path = "/projects/impetuous";
        key = "github-impetuous";
        submoduleKeys = {
          ".opencode/skills/upgrade-k8s" = "gitea-opencode-skill-upgrade-k8s";
        };
      }
    ];
  };

  aldosterone = {
    projects = [
      {
        name = "uslegal";
        repo = "git@gitea.impetuo.us:austin/uslegal.git";
        path = "/projects/uslegal";
        key = "gitea-uslegal";
      }
      {
        name = "uslegal-opencode";
        repo = "git@gitea.impetuo.us:uslegal/opencode-config.git";
        path = "/projects/uslegal-opencode";
        key = "gitea-uslegal-opencode-config";
      }
      {
        name = "template-discovery-requests";
        repo = "git@gitea.impetuo.us:uslegal/template-discovery-requests.git";
        path = "/projects/templates/discovery-requests";
        key = "gitea-template-discovery-requests";
      }
      {
        name = "template-discovery-responses";
        repo = "git@gitea.impetuo.us:uslegal/template-discovery-responses.git";
        path = "/projects/templates/discovery-responses";
        key = "gitea-template-discovery-responses";
      }
      {
        name = "template-letter";
        repo = "git@gitea.impetuo.us:uslegal/template-letter.git";
        path = "/projects/templates/letter";
        key = "gitea-template-letter";
      }
      {
        name = "template-motion";
        repo = "git@gitea.impetuo.us:uslegal/template-motion.git";
        path = "/projects/templates/motion";
        key = "gitea-template-motion";
      }
      {
        name = "template-praecipe";
        repo = "git@gitea.impetuo.us:uslegal/template-praecipe.git";
        path = "/projects/templates/praecipe";
        key = "gitea-template-praecipe";
      }
    ];
  };
}
