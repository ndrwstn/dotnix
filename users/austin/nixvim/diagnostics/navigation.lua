-- users/austin/nixvim/diagnostics/navigation.lua
--
-- Buffer-local mappings for recognized USLEGAL buffers and for the custom
-- USLEGAL Trouble pane buffers. Ordinary Neovim/LaTeX mappings remain intact.

local config = require("uslegal.config")
local context = require("uslegal.context")
local collect = require("uslegal.collect")
local policy = require("uslegal.policy")

local M = {}

local state = {
  uslegal_mapped = {},
  le_mapped = {},
  trouble_mapped = {},
  warned = false,
}

local function notify_error(prefix, err)
  if state.warned then
    return
  end
  state.warned = true
  vim.schedule(function()
    vim.notify(prefix .. ": " .. tostring(err), vim.log.levels.ERROR)
  end)
end

local function safe_call(what, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then
    notify_error("USLEGAL diagnostics " .. what .. " failed", err)
  end
end

local function toggle_pane()
  require("uslegal.trouble").toggle_pane()
end

local function focus_toggle()
  require("uslegal.trouble").focus_toggle()
end

local function toggle_inventory()
  require("uslegal.trouble").toggle_inventory()
end

local function jump_to_record(record)
  local win = vim.api.nvim_get_current_win()
  local bufnr = record.bufnr
  if not (bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr)) then
    bufnr = vim.fn.bufnr(record.filename)
    if not (bufnr and bufnr > 0 and vim.api.nvim_buf_is_valid(bufnr)) then
      if record.filename and vim.uv.fs_stat(record.filename) then
        vim.cmd("edit " .. vim.fn.fnameescape(record.filename))
        bufnr = vim.api.nvim_get_current_buf()
      else
        return false
      end
    end
    if not vim.api.nvim_buf_is_loaded(bufnr) then
      bufnr = vim.fn.bufadd(record.filename)
      vim.fn.bufload(bufnr)
    end
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return false
    end
    vim.api.nvim_win_set_buf(win, bufnr)
  end
  local line = math.max(1, record.lnum or 1)
  local col = math.max(0, record.col or 0)
  pcall(vim.cmd, "normal! m'")
  pcall(vim.api.nvim_win_set_cursor, win, { line, col })
  return true
end

local function file_order(ctx, records)
  local rank = {}
  local next_rank = 1
  for _, path in ipairs(ctx.source_order or {}) do
    if not rank[path] then
      rank[path] = next_rank
      next_rank = next_rank + 1
    end
  end
  local extra = {}
  for _, record in ipairs(records) do
    local path = record.filename
    if path and not rank[path] then
      extra[path] = true
    end
  end
  local extra_list = {}
  for path in pairs(extra) do
    extra_list[#extra_list + 1] = path
  end
  table.sort(extra_list)
  for _, path in ipairs(extra_list) do
    rank[path] = next_rank
    next_rank = next_rank + 1
  end
  return rank, next_rank
end

local function compare_keys(a, b)
  if a[1] ~= b[1] then
    return a[1] < b[1] and -1 or 1
  end
  if a[2] ~= b[2] then
    return a[2] < b[2] and -1 or 1
  end
  if a[3] ~= b[3] then
    return a[3] < b[3] and -1 or 1
  end
  return 0
end

function M.navigate_combined(direction, count)
  local ctx = context.context_for_buf(0)
  if not ctx then
    -- Defensive fallback if context disappeared while a mapping was queued.
    for _ = 1, math.max(1, count or 1) do
      if direction > 0 then
        vim.diagnostic.goto_next()
      else
        vim.diagnostic.goto_prev()
      end
    end
    return
  end

  local records = collect.gather(ctx, { inventory = false })
  if #records == 0 then
    return
  end

  local rank, next_rank = file_order(ctx, records)
  local cur_path = context.canonical_path(vim.api.nvim_buf_get_name(0))
  local cur_rank = cur_path and rank[cur_path] or next_rank
  local cursor = vim.api.nvim_win_get_cursor(0)
  local cur_key = { cur_rank, cursor[1], cursor[2] }

  table.sort(records, function(a, b)
    local ka = { rank[a.filename] or next_rank, a.lnum or 1, a.col or 0 }
    local kb = { rank[b.filename] or next_rank, b.lnum or 1, b.col or 0 }
    local cmp = compare_keys(ka, kb)
    if cmp ~= 0 then
      return cmp < 0
    end
    local pa = a.priority_rank or 99
    local pb = b.priority_rank or 99
    if pa ~= pb then
      return pa < pb
    end
    return tostring(a.producer or "") < tostring(b.producer or "")
  end)

  local n = #records
  local steps = math.max(1, count or 1)
  local target_index = nil
  if direction > 0 then
    local first_after = nil
    for i, record in ipairs(records) do
      local key = {
        rank[record.filename] or next_rank,
        record.lnum or 1,
        record.col or 0,
      }
      if compare_keys(key, cur_key) > 0 then
        first_after = i
        break
      end
    end
    local start = first_after or 1
    target_index = ((start - 1 + (steps - 1)) % n) + 1
  else
    local last_before = nil
    for i, record in ipairs(records) do
      local key = {
        rank[record.filename] or next_rank,
        record.lnum or 1,
        record.col or 0,
      }
      if compare_keys(key, cur_key) < 0 then
        last_before = i
      end
    end
    local start = last_before or n
    target_index = ((start - 1 - (steps - 1)) % n) + 1
  end

  jump_to_record(records[target_index])
end

function M.explain_cursor()
  local ctx = context.context_for_buf(0)
  if not ctx then
    vim.diagnostic.open_float({ scope = "cursor", source = true })
    return
  end
  local records = collect.gather(ctx, { inventory = true })
  local buf = vim.api.nvim_get_current_buf()
  local path = context.canonical_path(vim.api.nvim_buf_get_name(buf))
  local line = vim.api.nvim_win_get_cursor(0)[1]
  local matches = {}
  for _, record in ipairs(records) do
    if
      (record.filename == path or record.bufnr == buf)
      and record.lnum <= line
      and ((record.end_lnum and line <= record.end_lnum) or (not record.end_lnum and record.lnum == line))
    then
      matches[#matches + 1] = record
    end
  end

  if #matches == 0 then
    vim.diagnostic.open_float({
      scope = "cursor",
      source = true,
      header = config.explain_header,
    })
    return
  end

  table.sort(matches, function(a, b)
    local pa = a.priority_rank or 99
    local pb = b.priority_rank or 99
    if pa ~= pb then
      return pa < pb
    end
    return (a.col or 0) < (b.col or 0)
  end)

  local lines = {}
  for _, record in ipairs(matches) do
    local sev = policy.severity_label(record.severity)
    local source = record.source_label or record.producer or "Diagnostic"
    local code = record.code ~= nil and (" (" .. tostring(record.code) .. ")") or ""
    local message = tostring(record.message or ""):gsub("%s*\n%s*", " ")
    lines[#lines + 1] = string.format("%s [%s] %s%s", sev, source, message, code)
  end

  local ok = pcall(function()
    vim.lsp.util.open_floating_preview(lines, "plaintext", {
      focus = false,
      border = "rounded",
      title = config.explain_header,
      title_pos = "center",
    })
  end)
  if not ok then
    vim.diagnostic.open_float({
      scope = "cursor",
      source = true,
      header = config.explain_header,
    })
  end
end

local uslegal_maps = {
  { "<leader>xx", toggle_pane, "USLEGAL diagnostics toggle" },
  { "<leader>xf", focus_toggle, "USLEGAL diagnostics focus toggle" },
  { "<leader>xa", toggle_inventory, "USLEGAL diagnostics inventory" },
  {
    "<leader>xd",
    function()
      require("uslegal.navigation").explain_cursor()
    end,
    "USLEGAL diagnostic float",
  },
}

local function apply_uslegal_maps(bufnr, uslegal)
  if uslegal then
    for _, item in ipairs(uslegal_maps) do
      vim.keymap.set("n", item[1], item[2], {
        buffer = bufnr,
        silent = true,
        desc = item[3],
      })
    end
    vim.keymap.set("n", "[d", function()
      M.navigate_combined(-1, vim.v.count1)
    end, { buffer = bufnr, silent = true, desc = "Previous USLEGAL diagnostic" })
    vim.keymap.set("n", "]d", function()
      M.navigate_combined(1, vim.v.count1)
    end, { buffer = bufnr, silent = true, desc = "Next USLEGAL diagnostic" })
    state.uslegal_mapped[bufnr] = true
  elseif state.uslegal_mapped[bufnr] then
    for _, item in ipairs(uslegal_maps) do
      pcall(vim.keymap.del, "n", item[1], { buffer = bufnr })
    end
    pcall(vim.keymap.del, "n", "[d", { buffer = bufnr })
    pcall(vim.keymap.del, "n", "]d", { buffer = bufnr })
    state.uslegal_mapped[bufnr] = nil
  end
end

local function ensure_vimtex_wrapper(bufnr)
  if state.le_mapped[bufnr] then
    return
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.keymap.set("n", "<localleader>le", function()
    require("uslegal.vimtex").errors_toggle()
  end, {
    buffer = bufnr,
    silent = true,
    desc = "VimTeX errors (USLEGAL: unified diagnostics)",
  })
  state.le_mapped[bufnr] = true
end

function M.ensure_trouble_maps(bufnr, win)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  win = win or vim.api.nvim_get_current_win()
  local info = nil
  if vim.api.nvim_win_is_valid(win) then
    local ok, w = pcall(function()
      return vim.w[win].trouble
    end)
    if ok and type(w) == "table" then
      info = w
    end
  end
  if not info or (info.mode ~= "uslegal" and info.mode ~= "uslegal_all") then
    return
  end
  if state.trouble_mapped[bufnr] == info.mode then
    return
  end
  vim.keymap.set("n", "<leader>xx", toggle_pane, {
    buffer = bufnr,
    silent = true,
    desc = "USLEGAL diagnostics toggle",
  })
  vim.keymap.set("n", "<leader>xf", focus_toggle, {
    buffer = bufnr,
    silent = true,
    desc = "USLEGAL diagnostics focus toggle",
  })
  vim.keymap.set("n", "<leader>xa", toggle_inventory, {
    buffer = bufnr,
    silent = true,
    desc = "USLEGAL diagnostics inventory",
  })
  state.trouble_mapped[bufnr] = info.mode
end

local function is_tex_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local ft = vim.bo[bufnr].filetype
  return ft == "tex" or ft == "plaintex" or ft == "latex"
end

local function apply_for_buffer(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  if vim.bo[bufnr].filetype == "trouble" then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
        M.ensure_trouble_maps(bufnr, win)
      end
    end
    return
  end
  if not is_tex_buffer(bufnr) then
    if state.uslegal_mapped[bufnr] then
      apply_uslegal_maps(bufnr, false)
    end
    return
  end
  local ok, ctx = xpcall(function()
    return context.context_for_buf(bufnr)
  end, debug.traceback)
  if not ok then
    notify_error("USLEGAL diagnostics mapping check failed", ctx)
    ctx = nil
  end
  apply_uslegal_maps(bufnr, ctx ~= nil)
  if ctx and vim.b[bufnr].vimtex ~= nil then
    ensure_vimtex_wrapper(bufnr)
  end
end

function M.refresh_for_main(_main_path)
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
      apply_for_buffer(bufnr)
    end
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("uslegal.diagnostics.navigation", { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(args)
      safe_call("buffer mapping", function()
        apply_for_buffer(args.buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    callback = function(args)
      safe_call("filetype mapping", function()
        apply_for_buffer(args.buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = function()
      safe_call("trouble window mapping", function()
        local buf = vim.api.nvim_get_current_buf()
        if vim.bo[buf].filetype == "trouble" then
          M.ensure_trouble_maps(buf, vim.api.nvim_get_current_win())
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventInitPost",
    callback = function()
      safe_call("VimTeX mapping setup", function()
        local buf = vim.api.nvim_get_current_buf()
        ensure_vimtex_wrapper(buf)
        apply_for_buffer(buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
    group = group,
    callback = function(args)
      state.uslegal_mapped[args.buf] = nil
      state.le_mapped[args.buf] = nil
      state.trouble_mapped[args.buf] = nil
    end,
  })
  vim.schedule(function()
    safe_call("initial mapping setup", function()
      local buf = vim.api.nvim_get_current_buf()
      if vim.api.nvim_buf_is_valid(buf) then
        apply_for_buffer(buf)
      end
    end)
  end)
end

M._internal = {
  state = state,
  apply_for_buffer = apply_for_buffer,
}

return M
