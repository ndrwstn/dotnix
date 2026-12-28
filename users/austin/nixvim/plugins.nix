# users/austin/nixvim/plugins.nix
{ pkgs
, texlivePackage
, lib
, ...
}:
let
  ltexPlus = import ./ltex-ls-plus-fork.nix { inherit pkgs; };
in
{
  clipboard = { register = "unnamedplus"; };

  # VimTeX: use tdf in the existing Rex pane on Darwin. Skim is kept as a
  # commented fallback below until the tdf workflow settles.
  globals = lib.mkIf pkgs.stdenv.isDarwin {
    vimtex_view_general_viewer = "tdf-rex";
    vimtex_view_general_options = "@pdf";
    vimtex_view_automatic = 0;
  };

  # Show diagnostic messages on the cursor line only. Keeps the buffer
  # readable (LTeX emits many INFO diagnostics) while avoiding the need to
  # open Trouble just to read a message.
  diagnostic.settings = {
    virtual_text = false;
    virtual_lines.current_line = true;
    severity_sort = true;
  };

  # Disable nixvim's auto-installed AI CLI dependencies
  # We use external installations instead (via autopkgs)
  dependencies.claude-code.enable = lib.mkForce false;
  dependencies.gemini.enable = lib.mkForce false;
  dependencies.opencode.enable = lib.mkForce false;

  plugins = {

    # ============================================================================
    # COMPLETION ENGINE
    # ============================================================================
    # Design Decision: Migrated from nvim-cmp to blink.cmp for:
    # - Better performance (Rust-based fuzzy matching)
    # - Native vim.snippet support (reduced luasnip dependency)
    # - Simpler configuration
    # ============================================================================
    blink-cmp = {
      enable = true;
      settings = {
        # Design Decision: Using "enter" preset with overrides for exclusive blink control
        # No preset - Enter always inserts newline, Ctrl+Enter accepts completion
        keymap = {
          preset = "none";
          "<C-n>" = [ "select_next" ];
          "<C-p>" = [ "select_prev" ];
          "<C-CR>" = [ "accept" "fallback" ];
        };



        appearance = {
          nerd_font_variant = "mono";
        };

        sources = {
          default = [ "lsp" "path" "snippets" "buffer" ];
        };

        cmdline = {
          sources = [ "buffer" "cmdline" ];
        };

        completion = {
          list = {
            selection = {
              preselect = true;
              auto_insert = false;
            };
          };
          menu = {
            auto_show = true;
            border = "rounded";
          };
          documentation = {
            auto_show = true;
            auto_show_delay_ms = 500;
          };
          ghost_text = {
            enabled = false;
          };
        };

        # Note: fuzzy config disabled due to version incompatibility with nixvim
        # The Rust fuzzy matcher works great with defaults (typo resistance, etc.)
        # Advanced options like frecency/proximity may not be available in nixvim's version
      };
    };

    # ============================================================================
    # SNIPPET ENGINE — custom luasnip snippets
    # ============================================================================
    # Using nixvim's built-in module (not extraPlugins) to keep luasnip's
    # dependencies (jsregexp → luajit) on the same nixpkgs as neovim
    luasnip = {
      enable = true;
      # For custom snippets, use fromLua, fromVscode, or fromSnipmate:
      # fromLua = [{ paths = ./luasnippets; }];
    };

    # ============================================================================
    # UI & BUFFER MANAGEMENT
    # ============================================================================
    bufferline = {
      enable = true;
      settings = {
        options = {
          diagnostics = "nvim_lsp";
          mode = "buffers";
          separator_style = "slant";
        };
      };
    };

    # ============================================================================
    # FORMATTING
    # ============================================================================
    conform-nvim = {
      enable = true;
      settings = {
        format_on_save = {
          timeout_ms = 500;
          lsp_fallback = true;
        };
        formatters = {
          nixpkgs-fmt = {
            command = "nixpkgs-fmt";
          };
          # Override sqlfluff to fix root detection issues
          sqlfluff = {
            command = "sqlfluff";
            args = [ "fix" "--dialect" "postgres" "-" ];
            stdin = true;
            # Only require cwd if config file is found
            require_cwd = false;
          };
        };
        formatters_by_ft = {
          lua = [ "stylua" ];
          python = [ "ruff" ];
          nix = [ "nixpkgs-fmt" ];
          markdown = [ "prettier" ];
          sh = [ "shfmt" ];
          bash = [ "shfmt" ];
          json = [ "prettier" ];
          yaml = [ "prettier" ];
          toml = [ "taplo" ];
          sql = [ "sqlfluff" ];
          latex = [ "latexindent" ];
        };
      };
    };

    # ============================================================================
    # LINTING
    # ============================================================================
    lint = {
      enable = true;
      autoLoad = true;
      lintersByFt = {
        gitcommit = [ "typos" ];
        markdown = [ "typos" ];
        plaintex = [ "chktex" ];
        tex = [ "chktex" "typos" ];
        text = [ "typos" ];
      };
      linters = {
        chktex = {
          ignore_exitcode = true;
        };
      };
    };

    # ============================================================================
    # GIT INTEGRATION
    # ============================================================================
    gitsigns = {
      enable = true;
      settings = {
        signs = {
          add = { text = "▎"; };
          change = { text = "▎"; };
          delete = { text = ""; };
          topdelete = { text = ""; };
          changedelete = { text = "▎"; };
          untracked = { text = "▎"; };
        };
      };
    };

    # Design Decision: Added diffview.nvim for advanced Git diff viewing
    # Complements gitsigns (which provides inline decorations)
    diffview = {
      enable = true;
      settings = {
        use_icons = true; # Requires nvim-web-devicons (already enabled)
        # Note: Let diffview handle missing mercurial gracefully with expected warning
      };
      # TODO: Configure diffview keybindings in keymaps.nix
      # Provides: :DiffviewOpen, :DiffviewFileHistory
    };

    # ============================================================================
    # NAVIGATION & MOTION
    # ============================================================================
    harpoon = {
      enable = true;
      # Removed enableTelescope since we're migrating to snacks.picker
    };

    # Design Decision: flash.nvim provides significantly faster navigation
    # than default f/t/search motions with labeled jumps
    flash = {
      enable = true;
      settings = {
        labels = "asdfghjklqwertyuiopzxcvbnm";
        search = {
          multi_window = true;
          mode = "exact";
        };
        jump = {
          jumplist = true;
          autojump = false;
        };
        label = {
          uppercase = true;
          current = true;
          after = true;
          before = false;
        };
        modes = {
          search = { enabled = false; };
          char = {
            enabled = true;
            jump_labels = false;
            # TODO: Consider customizing keys if non-standard motions needed
            # Note: nixvim requires attribute set format { f = {}; F = {}; }, not list [ "f" "F" ]
            # Default keys are: f, F, t, T, ;, , (standard vim motions)
          };
        };
      };
    };

    tmux-navigator.enable = true;

    # ============================================================================
    # LSP CONFIGURATION
    # ============================================================================
    lsp = {
      enable = true;

      # Integrate blink.cmp capabilities with LSP
      capabilities = ''
        require('blink.cmp').get_lsp_capabilities()
      '';

      # Clear omnifunc to prevent native LSP completion from competing with blink
      # Workaround: Disable incremental LSP sync to avoid neovim 0.12.3 assertion
      # bug in sync.lua:136 (compute_start_range). See neovim issue #33224.
      # Full sync is safe per LSP spec and avoids the bug entirely.
      # TODO (2026-07-05): Re-evaluate - remove allow_incremental_sync = false if
      # neovim has fixed issue #33224 upstream. Check if 0.12.4+ is available.
      onAttach = ''
        return function(client, bufnr)
          vim.bo[bufnr].omnifunc = nil
          client.flags.allow_incremental_sync = false
        end
      '';

      servers = {
        # tex
        texlab = {
          enable = true;
          # USLEGAL defines citation keys with custom \create* macros, not BibTeX,
          # so texlab flags every \cite key as UndefinedCitation (code 11).
          # Drop only those diagnostics in recognized USLEGAL documents,
          # resolving included files through their VimTeX main document instead
          # of looking for the word "uslegal" in the first 80 buffer lines.
          # Keep UndefinedLabel (code 10) and all other texlab diagnostics, and
          # leave ordinary LaTeX documents untouched.
          extraOptions.handlers."textDocument/publishDiagnostics".__raw = ''
            function(err, result, ctx)
              local ok_policy, policy = pcall(require, "uslegal.policy")
              local ok_context, uslegal_context = pcall(require, "uslegal.context")
              if ok_policy and ok_context
                  and result and result.uri and result.diagnostics then
                local ok_doc, doc_ctx = pcall(function()
                  local path = vim.uri_to_fname(result.uri)
                  return uslegal_context.context_for_path(path)
                end)
                if ok_doc and doc_ctx and doc_ctx.is_uslegal then
                  result.diagnostics = policy.filter_texlab_diagnostics(
                    result.diagnostics,
                    true
                  )
                end
              end

              return vim.lsp.handlers["textDocument/publishDiagnostics"](err, result, ctx)
            end
          '';
        };
        # nix
        nil_ls.enable = true;
        # python
        pyright.enable = true;
        # lua
        lua_ls.enable = true;
        # markdown
        marksman = {
          enable = true;
          # Use marksman binary from user packages (already installed via default.nix)
          package = null;
          cmd = [ "/etc/profiles/per-user/austin/bin/marksman" ];
        };
        # prose / grammar
        ltex_plus = {
          enable = true;
          package = ltexPlus;
          extraOptions.init_options.ltex.externalFiles.managedByEditor = false;
          settings = {
            ltex = {
              language = "en-US";
              languageToolHttpServerUri = "https://languagetool.impetuo.us";
              checkFrequency = "manual";
              dictionary."en-US" = [
                ":\${workspaceFolder}/uslegal/ltex.dictionary.en-US.txt"
              ];
              enabled = [
                "markdown"
                "latex"
                "tex"
                "plaintex"
                "text"
                "gitcommit"
              ];
              latex.commands = {
                "\\brackets[]" = "inline";
              };
            };
          };
        };
        # sql
        sqlls = {
          enable = true;
          package = pkgs.sqls;
          cmd = [ "${pkgs.sqls}/bin/sqls" ];
        };
      };
    };

    # ============================================================================
    # SNACKS.NVIM - QoL UTILITIES COLLECTION
    # ============================================================================
    # Design Decision: Replacing telescope, neo-tree, alpha, project-nvim
    # This is a TRIAL BASIS migration - if picker/explorer don't work well,
    # we can revert to old/neovim-20251118 branch and restore telescope/neo-tree
    # ============================================================================
    snacks = {
      enable = true;
      settings = {
        # Core performance modules
        bigfile = { enabled = true; };
        quickfile = { enabled = true; };

        # UI Replacements (TRIAL BASIS)
        dashboard = {
          enabled = true;
          # Note: Cannot use preset = "compact" because it includes 'startup' section
          # which requires lazy.nvim (not available in nixvim)
          # Custom sections that work without lazy.nvim:
          sections = [
            { section = "header"; }
            { section = "keys"; gap = 1; padding = 1; }
            # Excluded: { section = "startup"; } - requires lazy.nvim
          ];
        };

        picker = {
          enabled = true;
          # Note: Flash integration disabled due to keymap configuration issues in nixvim
          # TODO: Revisit flash integration after confirming correct nixvim syntax
        };

        explorer = {
          enabled = true;
        };

        # Utilities
        words = { enabled = false; }; # Disabled: interacts badly with scroll, causes cursor jumps on ESC (#236)
        gitbrowse = { enabled = true; };
        bufdelete = { enabled = true; };
        scroll = { enabled = false; }; # Disabled: InsertLeave handler causes view/cursor jumping on ESC
        statuscolumn = { enabled = true; };
        indent = { enabled = true; };
        scope = { enabled = true; };
        input = { enabled = true; };
        terminal = { enabled = true; };
        scratch = { enabled = true; };
        rename = { enabled = true; };
        dim = { enabled = true; };
        notifier = { enabled = true; };
        zen = { enabled = true; };
        image = { enabled = true; };
      };
    };

    # ============================================================================
    # STATUSLINE & UI
    # ============================================================================
    lualine.enable = true;
    noice = {
      enable = true;
      settings = {
        lsp = {
          override = {
            "vim.lsp.util.convert_input_to_markdown_lines" = true;
            "vim.lsp.util.stylize_markdown" = true;
            "cmp.entry.get_documentation" = true;
          };
        };
        presets = {
          lsp_doc_border = true;
        };
      };
    };

    # Design Decision: REMOVED dressing.nvim - using snacks.input instead
    # Snacks provides input/select UI that replaces dressing functionality

    # ============================================================================
    # TREESITTER
    # ============================================================================
    treesitter = {
      enable = true;

      settings = {
        ensure_installed = [
          "nix"
          "markdown"
          "markdown_inline"
          "python"
          "sql"
          "lua"
          "latex"
          "bash"
          "json"
          "yaml"
          "diff"
          "toml"
          "norg" # For snacks.image documentation
        ];
      };
    };

    # ============================================================================
    # DIAGNOSTICS & TROUBLE
    # ============================================================================
    trouble = {
      enable = true;
      settings = {
        # Focus the list when opened so its keymaps work immediately.
        focus = true;
        # Custom USLEGAL modes are implemented in the diagnostics Lua modules;
        # their sources are registered at runtime via Trouble's custom source
        # API. These modes are used only for recognized USLEGAL documents.
        modes = {
          uslegal = {
            desc = "USLEGAL diagnostics";
            auto_open = false;
            auto_close = false;
            auto_preview = false;
            auto_refresh = false;
            focus = false;
            pinned = false;
            open_no_results = true;
            warn_no_results = true;
            max_items = 500;
            win = {
              type = "split";
              position = "bottom";
              size = 12;
            };
            keys = {
              j = "next";
              k = "prev";
            };
            sections = [
              {
                title = "{hl:Title}COMPILATION{hl} {count}";
                source = "uslegal.compilation";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}CITATION{hl} {count}";
                source = "uslegal.citation";
                sort = [ "citation_rank" "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}SPELLING{hl} {count}";
                source = "uslegal.spelling";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}WRITING{hl} {count}";
                source = "uslegal.writing";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}TECHNICAL{hl} {count}";
                source = "uslegal.technical";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
            ];
          };
          uslegal_all = {
            desc = "USLEGAL diagnostics (all/inventory)";
            auto_open = false;
            auto_close = false;
            auto_preview = false;
            auto_refresh = false;
            focus = false;
            pinned = false;
            open_no_results = true;
            warn_no_results = true;
            max_items = 500;
            win = {
              type = "split";
              position = "bottom";
              size = 12;
            };
            keys = {
              j = "next";
              k = "prev";
            };
            sections = [
              {
                title = "{hl:Title}COMPILATION{hl} {count}";
                source = "uslegal.all_compilation";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}CITATION{hl} {count}";
                source = "uslegal.all_citation";
                sort = [ "citation_rank" "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}SPELLING{hl} {count}";
                source = "uslegal.all_spelling";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}WRITING{hl} {count}";
                source = "uslegal.all_writing";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
              {
                title = "{hl:Title}TECHNICAL{hl} {count}";
                source = "uslegal.all_technical";
                sort = [ "priority_rank" "filename" "pos" "message" ];
                format = "{severity_icon} {message} {basename} {pos} {producer} {code}";
              }
            ];
          };
        };
      };
    };

    # ============================================================================
    # SPECIALIZED PLUGINS
    # ============================================================================
    # Markdown rendering
    render-markdown = {
      enable = true;
      settings = {
        preset = "none";
        enabled = true;
        restart_highlighter = true;
        # Disable latex support to avoid missing tools warning
        latex = {
          enabled = false;
        };
      };
    };

    # LaTeX support
    vimtex = {
      enable = true;
      texlivePackage = texlivePackage;
      settings = {
        # tdf is the current Darwin viewer; see `tdf-rex` in default.nix.
        # Skim remains installed via Homebrew. To switch back, set
        # view_method = "skim" and remove the Darwin general-viewer globals
        # at the top of this file.
        # TODO: add a :SkimView command/keybind for SyncTeX once the tdf
        # workflow settles.
        view_method = (if pkgs.stdenv.isDarwin then "general" else "zathura");
        # Default to lualatex without requiring magic comments in every file
        compiler_latexmk_engines = {
          _ = "-lualatex";
        };
        compiler_latexmk = {
          options = [
            "-verbose"
            "-file-line-error"
            "-synctex=1"
            "-interaction=nonstopmode"
          ];
        };
        # Add custom file patterns to vimtex-clean commands
        compiler_clean_paths = [
          "*.toa"
          "_minted*"
        ];
        # VimTeX still parses and collects quickfix findings, but the
        # diagnostics module owns automatic presentation:
        #   * recognized USLEGAL documents route compiler results to Trouble,
        #   * ordinary LaTeX keeps native quickfix behavior reproduced by the
        #     dispatcher (including the previous Underfull/Overfull filter).
        # Layout filtering therefore moves downstream of VimTeX's parser so
        # USLEGAL proof/final and the inventory can inspect layout warnings.
        quickfix_mode = 0;
      };
    };

    # Design Decision: obsidian.nvim for Obsidian-style note-taking
    # Works standalone without Obsidian app, requires .obsidian/ folder
    # TODO: Re-enable obsidian.nvim after vaults are synced across all machines
    obsidian = {
      enable = false;
      settings = {
        # TODO: Evaluate iCloud path for vault - may want local path instead
        # Current: iCloud sync'd vault (may have sync conflicts if editing on multiple devices)
        # Alternative: Local vault with manual sync or git
        # TODO: Consider enabling daily_notes, templates, completion features when workflow is established
        workspaces = [
          {
            name = "Primary";
            path = "~/Library/Mobile Documents/iCloud~md~obsidian/Documents/Primary";
          }
        ];
        # Disable legacy commands to suppress deprecation warning
        legacy_commands = false;
      };
    };

    # ============================================================================
    # PRODUCTIVITY & UTILITIES
    # ============================================================================
    web-devicons.enable = true;
    which-key.enable = true;

    # Design Decision: persistence.nvim for automatic session management
    # Complements snacks.picker.projects() for project switching
    persistence = {
      enable = true;
      settings = {
        dir = {
          __raw = ''vim.fn.expand(vim.fn.stdpath("state") .. "/sessions/")'';
        };
        options = [ "buffers" "curdir" "tabpages" "winsize" ];
      };
    };

    # Design Decision: REMOVED zen-mode.nvim - using snacks.zen instead
    # Snacks provides zen mode with better integration

    # ============================================================================
    # CODE OVERVIEW
    # ============================================================================
    # Note: codewindow.nvim (minimap) is DISABLED for NixOS 26.05 compat.
    # It depended on nvim-treesitter-legacy which conflicts with the new
    # nvim-treesitter (main branch). Treesitter grammars provide adequate
    # code understanding. Remove this entire comment block when resolved.

    # ============================================================================
    # TEXT MANIPULATION
    # ============================================================================
    # Auto-pairs for automatic bracket/quote closing
    nvim-autopairs = {
      enable = true;
      settings = {
        map_cr = false; # Disable autopairs' own <CR> mapping to avoid conflicts
      };
    };

    # Highlight and search TODO/FIXME comments
    todo-comments = {
      enable = true;
      settings = {
        signs = true;
        keywords = {
          FIX = { icon = " "; color = "error"; alt = [ "FIXME" "BUG" "FIXIT" "ISSUE" ]; };
          TODO = { icon = " "; color = "info"; };
          HACK = { icon = " "; color = "warning"; alt = [ "WARNING" "XXX" ]; };
          WARN = { icon = " "; color = "warning"; alt = [ "WARNING" "XXX" ]; };
          PERF = { icon = " "; alt = [ "OPTIM" "PERFORMANCE" "OPTIMIZE" ]; };
          NOTE = { icon = " "; color = "hint"; alt = [ "INFO" ]; };
          TEST = { icon = "⏲ "; color = "test"; alt = [ "TESTING" "PASSED" "FAILED" ]; };
          AGENT = { icon = "󰚩 "; color = "warning"; };
        };
      };
    };

    # Surround text objects with quotes/brackets/tags
    # nvim-surround v4 rejects the old `setup({ keymaps = ... })` option.
    # The defaults (ys/yss/yS/S/gS/ds/cs/cS, <C-g>s/<C-g>S) are what we want,
    # so no settings block is needed.
    nvim-surround = {
      enable = true;
    };
  };

  # Configure early diffview setting and clean up redundant configurations
  extraConfigLua = ''
    -- Set diffview configuration early before plugin loads (removed - using plugin settings instead)
    -- vim.g.diffview_hg_cmd = false  -- Moved to plugin.diffview.settings
  '';
}
