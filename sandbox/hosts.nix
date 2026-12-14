# Sandbox provisioning registry, keyed by the hostname CloudInit assigns.
#
# The encrypted secret (sandbox/secrets.age) is the repo -> deploy-key
# authority. This file only lists what to clone and where; the git-ssh wrapper
# resolves each parent and submodule repository to a key from the decrypted
# secret at boot.
#
# VMID/MAC/IP/DNS live in sandbox/inventory.jsonc.
{
  epinephrine = {
    projects = [
      {
        name = "nix";
        repo = "git@github.com:ndrwstn/dotnix.git";
        path = "/projects/nix";
      }
      # An editable checkout of the normal OpenCode config. Hosts without this
      # project get a pull-only clone in ~/.config/opencode/repo instead.
      {
        name = "opencode";
        repo = "git@gitea.impetuo.us:austin/opencode-config.git";
        path = "/projects/opencode";
      }
      {
        name = "impetuous";
        repo = "git@github.com:ndrwstn/khc-production.git";
        path = "/projects/impetuous";
      }
      {
        name = "nixautopkgs";
        repo = "git@github.com:ndrwstn/nixautopkgs.git";
        path = "/projects/nixautopkgs";
      }
    ];
  };

  aldosterone = {
    projects = [
      {
        name = "uslegal";
        repo = "git@gitea.impetuo.us:austin/uslegal.git";
        path = "/projects/uslegal";
      }
      {
        name = "uslegal-opencode";
        repo = "git@gitea.impetuo.us:uslegal/opencode-config.git";
        path = "/projects/uslegal-opencode";
      }
      {
        name = "template-discovery-requests";
        repo = "git@gitea.impetuo.us:uslegal/template-discovery-requests.git";
        path = "/projects/templates/discovery-requests";
      }
      {
        name = "template-discovery-responses";
        repo = "git@gitea.impetuo.us:uslegal/template-discovery-responses.git";
        path = "/projects/templates/discovery-responses";
      }
      {
        name = "template-letter";
        repo = "git@gitea.impetuo.us:uslegal/template-letter.git";
        path = "/projects/templates/letter";
      }
      {
        name = "template-motion";
        repo = "git@gitea.impetuo.us:uslegal/template-motion.git";
        path = "/projects/templates/motion";
      }
      {
        name = "template-praecipe";
        repo = "git@gitea.impetuo.us:uslegal/template-praecipe.git";
        path = "/projects/templates/praecipe";
      }
    ];
  };
}
