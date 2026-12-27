-- users/austin/nixvim/diagnostics/trouble.lua
--
-- Unified stage-aware Trouble presentation for USLEGAL documents.
-- Uses Trouble's supported custom source API and modes defined in plugins.nix.
-- One pane is shared between the ordinary stage-aware view and the
-- comprehensive inventory; automatic opening never steals focus.

local config = require("uslegal.config")
local policy = require("uslegal.policy")
local context = require("uslegal.context")
local collect = require("uslegal.collect")

local M = {}

local state = {
  orig_win = nil,
  tracked_win = nil,
  displayed_main = nil,
  displayed_by_mode = {},
  auto_opened = false,
  interacted = false,
  manual = false,
  last_fingerprint = nil,
  suppressed_fingerprint = nil,
  closing = false,
  opening = false,
  refresh_scheduled = false,
  diag_refresh_scheduled = false,
  title_scheduled = false,
  opening_check_scheduled = false,
}

local function notify_error(prefix, err)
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

local function trouble_window_info(win)
  if not win or win <= 0 or not vim.api.nvim_win_is_valid(win) then
    return nil
  end
  local ok, info = pcall(function()
    return vim.w[win].trouble
  end)
  if ok and type(info) == "table" and (info.mode == "uslegal" or info.mode == "uslegal_all") then
    return info
  end
  return nil
end

local function is_uslegal_trouble_win(win)
  return trouble_window_info(win) ~= nil
end

local function current_trouble_mode()
  local win = vim.api.nvim_get_current_win()
  local info = trouble_window_info(win)
  return info and info.mode or nil, info and win or nil
end

local function open_mode()
  local cur_mode = current_trouble_mode()
  if cur_mode then
    return cur_mode
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local info = trouble_window_info(win)
    if info then
      return info.mode, win
    end
  end
  return nil
end

local function active_context_for_ui()
  local ctx = context.context_for_buf(0)
  if ctx then
    return ctx
  end
  if state.displayed_main then
    return context.get_context_by_main(state.displayed_main)
  end
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" then
    return context.context_for_path(name)
  end
  return nil
end

local function resolve_ctx_from_main(main)
  if not main then
    return nil
  end
  local ctx = nil
  if main.buf and vim.api.nvim_buf_is_valid(main.buf) then
    ctx = context.context_for_buf(main.buf)
  end
  if not ctx and main.filename and main.filename ~= "" then
    ctx = context.context_for_path(main.filename)
  end
  if ctx and ctx.is_uslegal then
    return ctx
  end
  -- Keep the pane bound to the last active USLEGAL document when focus moves
  -- to an unrelated split/filetype; never treat that focus as a global filter.
  if state.displayed_main then
    local previous = context.get_context_by_main(state.displayed_main)
    if previous and previous.is_uslegal then
      return previous
    end
  end
  return nil
end

local function fingerprint_records(stage, records)
  local parts = { tostring(stage or "") }
  local ordered = {}
  for _, record in ipairs(records) do
    ordered[#ordered + 1] = table.concat({
      record.category or "",
      record.section or "",
      record.origin or "",
      record.producer or "",
      record.filename or "",
      tostring(record.lnum or 0),
      tostring(record.col or 0),
      tostring(record.message or ""):gsub("%s+", " "),
      tostring(record.code or ""),
      tostring(record.citation_rank or ""),
    }, "|")
  end
  table.sort(ordered)
  parts[#parts + 1] = table.concat(ordered, "\n")
  local data = table.concat(parts, "\n")
  -- Simple deterministic hash to avoid retaining large strings.
  local hash = 5381
  for i = 1, #data do
    hash = (hash * 33 + data:byte(i)) % 4294967296
  end
  return tostring(hash)
end

local function current_display_fingerprint()
  local main_path = state.displayed_main
  if not main_path then
    local cur = current_trouble_mode()
    if cur then
      local main = require("trouble.view.main").get()
      local ctx = main and resolve_ctx_from_main(main) or nil
      main_path = ctx and ctx.main_path or nil
    end
  end
  local ctx = main_path and context.get_context_by_main(main_path) or nil
  if not ctx then
    ctx = active_context_for_ui()
  end
  if not ctx then
    return nil
  end
  return fingerprint_records(ctx.stage, collect.gather(ctx, { inventory = false }))
end

local function find_window_for_main(main_path)
  if not main_path then
    return nil
  end
  local cur = vim.api.nvim_get_current_win()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if not is_uslegal_trouble_win(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local name = context.canonical_path(vim.api.nvim_buf_get_name(buf))
      if name == main_path then
        return win
      end
    end
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if not is_uslegal_trouble_win(win) then
      local buf = vim.api.nvim_win_get_buf(win)
      local ctx = context.context_for_buf(buf)
      if ctx and ctx.main_path == main_path then
        return win
      end
    end
  end
  if not is_uslegal_trouble_win(cur) then
    return cur
  end
  return nil
end

local function update_titles()
  local trouble = require("trouble")
  if not trouble then
    return
  end
  local ctx = nil
  local main_path = state.displayed_main
  if main_path then
    ctx = context.get_context_by_main(main_path)
  end
  if not ctx then
    if state.displayed_by_mode.uslegal then
      ctx = context.get_context_by_main(state.displayed_by_mode.uslegal)
    end
    if not ctx and state.displayed_by_mode.uslegal_all then
      ctx = context.get_context_by_main(state.displayed_by_mode.uslegal_all)
    end
    if not ctx then
      ctx = active_context_for_ui()
    end
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local info = trouble_window_info(win)
    if info then
      state.tracked_win = win
      local mode_main = state.displayed_by_mode[info.mode]
      local label = (mode_main and context.get_context_by_main(mode_main)) or ctx
      local title = ""
      if label and label.is_uslegal then
        local stage = label.stage_known and tostring(label.stage):upper() or "UNKNOWN STAGE"
        title = " USLEGAL · " .. stage .. (info.mode == "uslegal_all" and " · ALL" or "") .. " "
      end
      local ok, current = pcall(vim.api.nvim_get_option_value, "winbar", { win = win })
      if ok and current ~= title then
        pcall(vim.api.nvim_set_option_value, "winbar", title, { win = win })
      end
      local ok_nav, navigation = pcall(require, "uslegal.navigation")
      if ok_nav and navigation and navigation.ensure_trouble_maps then
        navigation.ensure_trouble_maps(vim.api.nvim_win_get_buf(win), win)
      end
    end
  end
end

local function schedule_update_titles()
  if state.title_scheduled then
    return
  end
  state.title_scheduled = true
  vim.schedule(function()
    state.title_scheduled = false
    local ok, err = xpcall(update_titles, debug.traceback)
    if not ok then
      notify_error("USLEGAL diagnostics title update failed", err)
    end
  end)
end

local function refresh_pane_in_place()
  local trouble = require("trouble")
  local refreshed = false
  for _, mode in ipairs({ "uslegal", "uslegal_all" }) do
    if trouble.is_open(mode) then
      trouble.refresh({ mode = mode })
      refreshed = true
    end
  end
  if refreshed then
    schedule_update_titles()
  end
  return refreshed
end

local function schedule_refresh_in_place()
  if state.refresh_scheduled then
    return
  end
  state.refresh_scheduled = true
  vim.defer_fn(function()
    state.refresh_scheduled = false
    if not open_mode() then
      return
    end
    local ok, err = xpcall(refresh_pane_in_place, debug.traceback)
    if not ok then
      notify_error("USLEGAL diagnostics refresh failed", err)
    end
  end, 50)
end

local function close_pane(reason)
  local trouble = require("trouble")
  local mode = open_mode()
  if not mode then
    return false
  end
  if reason == "user" then
    local fp = current_display_fingerprint()
    if fp then
      state.suppressed_fingerprint = fp
    end
  end
  state.closing = true
  local ok, err = xpcall(function()
    if trouble.is_open("uslegal") then
      trouble.close({ mode = "uslegal" })
    end
    if trouble.is_open("uslegal_all") then
      trouble.close({ mode = "uslegal_all" })
    end
  end, debug.traceback)
  state.closing = false
  if not ok then
    notify_error("USLEGAL Trouble close failed", err)
    return false
  end
  state.auto_opened = false
  state.manual = false
  state.interacted = false
  state.displayed_main = nil
  state.displayed_by_mode = {}
  state.tracked_win = nil
  schedule_update_titles()
  return true
end

local function open_pane(mode, opts)
  opts = opts or {}
  if state.opening then
    return false
  end
  state.opening = true
  local ok, result = xpcall(function()
    local trouble = require("trouble")
    local current_win = vim.api.nvim_get_current_win()
    local focus = opts.focus == true
    local other = mode == "uslegal" and "uslegal_all" or "uslegal"
    local focused_mode = current_trouble_mode()
    local was_trouble_focused = focused_mode ~= nil and is_uslegal_trouble_win(current_win)

    if opts.orig_win and vim.api.nvim_win_is_valid(opts.orig_win) and not is_uslegal_trouble_win(opts.orig_win) then
      state.orig_win = opts.orig_win
    end
    if
      not state.orig_win
      or not vim.api.nvim_win_is_valid(state.orig_win)
      or is_uslegal_trouble_win(state.orig_win)
    then
      local candidate = find_window_for_main(opts.main_path)
      if candidate and not is_uslegal_trouble_win(candidate) then
        state.orig_win = candidate
      end
    end

    if trouble.is_open(other) then
      state.closing = true
      local ok_close, close_err = pcall(function()
        trouble.close({ mode = other })
      end)
      state.closing = false
      if not ok_close then
        notify_error("USLEGAL Trouble mode switch failed", close_err)
        return false
      end
      if was_trouble_focused then
        focus = true
      end
    end

    if trouble.is_open(mode) then
      if opts.refresh ~= false then
        trouble.refresh({ mode = mode })
      end
      if focus then
        trouble.focus({ mode = mode, refresh = false })
      end
    else
      trouble.open({
        mode = mode,
        focus = focus,
        new = false,
        refresh = true,
        warn_no_results = opts.auto and false or true,
      })
    end

    if opts.auto then
      state.auto_opened = true
      state.manual = false
      state.interacted = false
    elseif focus then
      state.manual = true
      state.auto_opened = false
      state.interacted = true
    end
    schedule_update_titles()
    return true
  end, debug.traceback)
  state.opening = false
  if not ok then
    notify_error("USLEGAL Trouble open failed", result)
    return false
  end
  return result
end

-- ---------------------------------------------------------------------------
-- Trouble custom source registration
-- ---------------------------------------------------------------------------

local function source_get(section, inventory)
  return function(cb, ctx)
    local main = ctx and ctx.main or nil
    local main_ctx = resolve_ctx_from_main(main)
    if not main_ctx then
      cb({})
      return
    end
    local mode = ctx and ctx.opts and ctx.opts.mode or (inventory and "uslegal_all" or "uslegal")
    local changed = state.displayed_main ~= main_ctx.main_path
    state.displayed_by_mode[mode] = main_ctx.main_path
    state.displayed_main = main_ctx.main_path
    if changed then
      schedule_update_titles()
    end
    local records = collect.gather(main_ctx, { inventory = inventory })
    if not inventory then
      state.last_fingerprint = fingerprint_records(main_ctx.stage, records)
    end
    local sections = collect.split_by_section(records)
    cb(collect.to_trouble_items(sections[section] or {}))
  end
end

local function build_source_get()
  local get = {}
  for _, section in ipairs(config.section_order or {}) do
    get[section] = source_get(section, false)
    get["all_" .. section] = source_get(section, true)
  end
  return get
end

local function register_source()
  local ok, sources = pcall(require, "trouble.sources")
  if not ok then
    return false
  end
  if sources.sources and sources.sources.uslegal then
    return true
  end
  sources.register("uslegal", {
    get = build_source_get(),
    highlights = {
      Message = "TroubleText",
      Producer = "Comment",
      Code = "Special",
      Category = "Comment",
    },
  })
  return true
end

-- ---------------------------------------------------------------------------
-- Manual pane actions
-- ---------------------------------------------------------------------------

function M.toggle_pane()
  local mode = open_mode()
  if mode then
    return close_pane("user")
  end
  local ctx = active_context_for_ui()
  local cur_win = vim.api.nvim_get_current_win()
  return open_pane("uslegal", {
    focus = true,
    main_path = ctx and ctx.main_path or nil,
    orig_win = (not is_uslegal_trouble_win(cur_win)) and cur_win or nil,
  })
end

function M.toggle_inventory()
  local pane_mode = open_mode()
  local cur_win = vim.api.nvim_get_current_win()
  local focused = current_trouble_mode() ~= nil
  local ctx = active_context_for_ui()
  local ok
  if pane_mode == "uslegal_all" then
    ok = open_pane("uslegal", {
      focus = focused,
      main_path = ctx and ctx.main_path or nil,
      orig_win = state.orig_win,
      refresh = true,
    })
  else
    ok = open_pane("uslegal_all", {
      focus = focused or pane_mode == nil,
      main_path = ctx and ctx.main_path or nil,
      orig_win = pane_mode and state.orig_win or cur_win,
      refresh = true,
    })
  end
  if ok then
    state.manual = true
    state.interacted = true
    state.auto_opened = false
  end
  return ok
end

function M.focus_toggle()
  local cur_win = vim.api.nvim_get_current_win()
  local mode = current_trouble_mode()
  if mode then
    local target = nil
    if
      state.orig_win
      and vim.api.nvim_win_is_valid(state.orig_win)
      and state.orig_win ~= cur_win
      and not is_uslegal_trouble_win(state.orig_win)
    then
      target = state.orig_win
    end
    if not target then
      local ok, main_mod = pcall(require, "trouble.view.main")
      if ok and type(main_mod) == "table" and type(main_mod.get) == "function" then
        local ok_get, main = pcall(main_mod.get)
        if
          ok_get
          and main
          and main.win
          and vim.api.nvim_win_is_valid(main.win)
          and main.win ~= cur_win
          and not is_uslegal_trouble_win(main.win)
        then
          target = main.win
        end
      end
    end
    if not target then
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if win ~= cur_win and not is_uslegal_trouble_win(win) and vim.api.nvim_win_get_config(win).relative == "" then
          target = win
          break
        end
      end
    end
    if target then
      vim.api.nvim_set_current_win(target)
      state.orig_win = target
      return true
    end
    return false
  end

  local ctx = active_context_for_ui()
  local pane_mode = open_mode()
  if not pane_mode then
    return open_pane("uslegal", {
      focus = true,
      main_path = ctx and ctx.main_path or nil,
      orig_win = cur_win,
    })
  end

  state.orig_win = cur_win
  state.interacted = true
  state.manual = true
  state.auto_opened = false
  local ok, err = xpcall(function()
    require("trouble").focus({ mode = pane_mode, refresh = false })
  end, debug.traceback)
  if not ok then
    notify_error("USLEGAL Trouble focus failed", err)
    return false
  end
  schedule_update_titles()
  return true
end

-- ---------------------------------------------------------------------------
-- Compilation and diagnostic updates
-- ---------------------------------------------------------------------------

function M.handle_compile_result(main_path, _snapshot)
  local canon = context.canonical_path(main_path) or main_path
  local ctx = context.context_for_main(canon)
  if not ctx or not ctx.is_uslegal then
    return
  end
  local records = collect.gather(ctx, { inventory = false })
  local should_open = policy.should_auto_open(records)
  local total = #records
  local fp = fingerprint_records(ctx.stage, records)
  local pane_mode = open_mode()

  if state.suppressed_fingerprint and state.suppressed_fingerprint ~= fp then
    state.suppressed_fingerprint = nil
  end

  if pane_mode then
    if state.displayed_main == ctx.main_path then
      if total == 0 and state.auto_opened and not state.interacted and not current_trouble_mode() then
        close_pane("auto_resolved")
        return
      end
      state.last_fingerprint = fp
      refresh_pane_in_place()
    end
    return
  end

  if should_open then
    if state.suppressed_fingerprint and state.suppressed_fingerprint == fp then
      return
    end
    local orig = find_window_for_main(ctx.main_path)
    local ok = open_pane("uslegal", {
      focus = false,
      auto = true,
      main_path = ctx.main_path,
      orig_win = orig,
    })
    if ok then
      state.auto_opened = true
      state.interacted = false
      state.manual = false
      state.last_fingerprint = fp
    end
  end
end

function M.on_context_change(main_path, old_ctx, new_ctx)
  schedule_update_titles()
  local pane_mode = open_mode()
  if not pane_mode then
    return
  end
  local affects_display = state.displayed_main == main_path
    or (old_ctx and old_ctx.main_path == state.displayed_main)
    or (new_ctx and new_ctx.main_path == state.displayed_main)
  if affects_display then
    if not new_ctx or not new_ctx.is_uslegal then
      close_pane("context")
    else
      schedule_refresh_in_place()
    end
  end
end

function M.on_diagnostics_changed(bufnr)
  if not open_mode() then
    return
  end
  local ctx = state.displayed_main and context.get_context_by_main(state.displayed_main) or active_context_for_ui()
  if not ctx or not ctx.is_uslegal then
    return
  end
  if bufnr and bufnr > 0 and not context.buf_belongs(bufnr, ctx) then
    return
  end
  if state.diag_refresh_scheduled then
    return
  end
  state.diag_refresh_scheduled = true
  vim.defer_fn(function()
    state.diag_refresh_scheduled = false
    if not open_mode() then
      return
    end
    local ok, err = xpcall(function()
      local current_ctx = state.displayed_main and context.get_context_by_main(state.displayed_main)
        or active_context_for_ui()
      if not current_ctx then
        return
      end
      local records = collect.gather(current_ctx, { inventory = false })
      if #records == 0 and state.auto_opened and not state.interacted and not current_trouble_mode() then
        close_pane("auto_resolved")
        return
      end
      state.last_fingerprint = fingerprint_records(current_ctx.stage, records)
      refresh_pane_in_place()
    end, debug.traceback)
    if not ok then
      notify_error("USLEGAL diagnostics refresh failed", err)
    end
  end, 100)
end

function M.on_enter()
  local cur = vim.api.nvim_get_current_win()
  if is_uslegal_trouble_win(cur) then
    if state.auto_opened then
      state.interacted = true
    end
    local ok, navigation = pcall(require, "uslegal.navigation")
    if ok and navigation and navigation.ensure_trouble_maps then
      navigation.ensure_trouble_maps(vim.api.nvim_get_current_buf(), cur)
    end
    schedule_update_titles()
    return
  end
  if open_mode() then
    schedule_refresh_in_place()
  end
  schedule_update_titles()
end

local function track_trouble_window(win)
  local info = trouble_window_info(win)
  if info then
    state.tracked_win = win
    if state.auto_opened and win == vim.api.nvim_get_current_win() then
      state.interacted = true
    end
    local ok, navigation = pcall(require, "uslegal.navigation")
    if ok and navigation and navigation.ensure_trouble_maps then
      navigation.ensure_trouble_maps(vim.api.nvim_win_get_buf(win), win)
    end
    schedule_update_titles()
  end
end

local function on_win_closed(closed_win)
  if state.tracked_win and closed_win == state.tracked_win then
    if not state.closing then
      local fp = current_display_fingerprint() or state.last_fingerprint
      if fp then
        state.suppressed_fingerprint = fp
      end
      state.auto_opened = false
      state.interacted = false
      state.manual = false
      state.displayed_main = nil
      state.displayed_by_mode = {}
    end
    state.tracked_win = nil
  end
end

function M.setup()
  if not register_source() then
    return false
  end
  local group = vim.api.nvim_create_augroup("uslegal.diagnostics.trouble", { clear = true })

  vim.api.nvim_create_autocmd("DiagnosticChanged", {
    group = group,
    callback = function(args)
      safe_call("diagnostic change handler", function()
        M.on_diagnostics_changed(args.buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
    group = group,
    callback = function()
      safe_call("enter handler", M.on_enter)
    end,
  })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(_)
      safe_call("buffer window enter handler", function()
        local win = vim.api.nvim_get_current_win()
        if trouble_window_info(win) then
          track_trouble_window(win)
        elseif open_mode() then
          schedule_refresh_in_place()
        end
        vim.schedule(function()
          safe_call("window tracking", function()
            local w = vim.api.nvim_get_current_win()
            if trouble_window_info(w) then
              track_trouble_window(w)
            end
          end)
        end)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      safe_call("window close handler", function()
        local ok, win = pcall(tonumber, args.match)
        if ok and win then
          on_win_closed(win)
        end
      end)
    end,
  })
  return true
end

M._internal = {
  state = state,
  fingerprint_records = fingerprint_records,
  update_titles = update_titles,
  close_pane = close_pane,
  source_get_table = build_source_get,
}

return M
