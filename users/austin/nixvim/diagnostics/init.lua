-- users/austin/nixvim/diagnostics/init.lua
--
-- Entry point for stage-aware USLEGAL diagnostics in Nixvim.
-- Loaded from Nix via package.preload (see diagnostics.nix).

local config = require("uslegal.config")
local context = require("uslegal.context")
local vimtex = require("uslegal.vimtex")
local trouble = require("uslegal.trouble")
local navigation = require("uslegal.navigation")

local M = {}

local initialized = false

local function fallback_to_vimtex_native()
  -- If our custom routing cannot initialize, restore VimTeX's previous
  -- automatic quickfix behavior and layout filtering so compiler feedback is
  -- never silently lost.
  vim.g.vimtex_quickfix_mode = 2
  vim.g.vimtex_quickfix_ignore_filters = { "Underfull", "Overfull" }
end

local function configure_diagnostic_presentation()
  vim.diagnostic.config({
    virtual_text = false,
    virtual_lines = function(_, bufnr)
      if context.safe_is_uslegal_buffer(bufnr) then
        return false
      end
      return { current_line = true }
    end,
    signs = function(_, bufnr)
      if context.safe_is_uslegal_buffer(bufnr) then
        -- Keep useful error/warning signs, avoid prominent signs for
        -- informational/style suggestions.
        return { severity = { min = vim.diagnostic.severity.WARN } }
      end
      return true
    end,
    severity_sort = true,
  })
end

function M.setup()
  if initialized then
    return true
  end
  initialized = true

  local ok_trouble, trouble_plugin = pcall(require, "trouble")
  if not ok_trouble or type(trouble_plugin) ~= "table" then
    fallback_to_vimtex_native()
    vim.schedule(function()
      vim.notify("USLEGAL diagnostics: trouble.nvim is unavailable; using VimTeX quickfix", vim.log.levels.WARN)
    end)
    return false
  end

  configure_diagnostic_presentation()
  context.setup()
  vimtex.setup()

  if not trouble.setup() then
    fallback_to_vimtex_native()
    vim.schedule(function()
      vim.notify("USLEGAL diagnostics: could not register Trouble source; using VimTeX quickfix", vim.log.levels.WARN)
    end)
    return false
  end

  navigation.setup()

  context.on_change(function(main_path, old_ctx, new_ctx)
    trouble.on_context_change(main_path, old_ctx, new_ctx)
    navigation.refresh_for_main(main_path)
  end)

  return true
end

-- Small helper for optional statusline integration without redesigning the
-- user's statusline. Returns e.g. "REVIEW", "UNKNOWN STAGE", or nil.
function M.stage_label(bufnr)
  local ctx = context.context_for_buf(bufnr or 0)
  if not ctx then
    return nil
  end
  if not ctx.stage_known then
    return "UNKNOWN STAGE"
  end
  return tostring(ctx.stage):upper()
end

function M.is_uslegal_buffer(bufnr)
  return context.safe_is_uslegal_buffer(bufnr or 0)
end

M._config = config
M._fallback_to_vimtex_native = fallback_to_vimtex_native
M._internal = {
  context = context._internal,
  vimtex = vimtex._internal,
  trouble = trouble._internal,
  navigation = navigation._internal,
}

return M
