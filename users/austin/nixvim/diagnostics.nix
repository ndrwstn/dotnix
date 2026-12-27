# users/austin/nixvim/diagnostics.nix
#
# Stage-aware USLEGAL diagnostics feature.
# Lua implementation files live in ./diagnostics/ and are embedded into the
# generated Neovim configuration via package.preload so no repository-relative
# runtime paths or user home paths are needed inside the Nix store.
{ lib, ... }:
let
  moduleFiles = {
    "uslegal" = ./diagnostics/init.lua;
    "uslegal.config" = ./diagnostics/config.lua;
    "uslegal.document" = ./diagnostics/document.lua;
    "uslegal.policy" = ./diagnostics/policy.lua;
    "uslegal.context" = ./diagnostics/context.lua;
    "uslegal.collect" = ./diagnostics/collect.lua;
    "uslegal.trouble" = ./diagnostics/trouble.lua;
    "uslegal.vimtex" = ./diagnostics/vimtex.lua;
    "uslegal.navigation" = ./diagnostics/navigation.lua;
  };

  preload = lib.concatStringsSep "\n" (
    lib.mapAttrsToList
      (
        name: file: ''
          package.preload["${name}"] = function()
          ${builtins.readFile file}
          end
        ''
      )
      moduleFiles
  );
in
{
  extraConfigLua = ''
    ${preload}

    local ok, err = xpcall(function()
      require("uslegal").setup()
    end, function(e)
      return debug.traceback(e, 2)
    end)
    if not ok then
      -- Bounded error handling: keep Neovim startup/editing healthy and
      -- restore VimTeX's native quickfix path so compilation feedback remains.
      vim.schedule(function()
        vim.notify(
          "USLEGAL diagnostics failed to initialize: " .. tostring(err),
          vim.log.levels.ERROR
        )
      end)
      vim.g.vimtex_quickfix_mode = 2
      vim.g.vimtex_quickfix_ignore_filters = { "Underfull", "Overfull" }
    end
  '';
}
