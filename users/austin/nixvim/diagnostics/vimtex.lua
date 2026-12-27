-- users/austin/nixvim/diagnostics/vimtex.lua
--
-- VimTeX compilation integration.
--
-- VimTeX's automatic native quickfix presentation is disabled globally
-- (g:vimtex_quickfix_mode = 0) without disabling quickfix collection. This
-- module captures VimTeX's parsed quickfix results synchronously on compile
-- completion and:
--   * stores a per-main-document snapshot for USLEGAL documents and routes
--     automatic display to the unified Trouble pane,
--   * reproduces the previous native quickfix presentation (mode 2, open on
--     warnings without stealing focus, existing Overfull/Underfull filtering)
--     for ordinary LaTeX documents.

local context = require("uslegal.context")

local M = {}

local state = {
  pre_qf = {}, -- main_path -> { title, changedtick, id }
  warned_error = false,
}

local function notify_error(prefix, err)
  if state.warned_error then
    return
  end
  state.warned_error = true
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

local function resolve_event_main()
  local cur = vim.api.nvim_get_current_buf()
  local info = context.vimtex_info(cur)
  if info and info.main_path then
    return info, cur
  end
  local matches = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local candidate = context.vimtex_info(b)
      if candidate and candidate.main_path and state.pre_qf[candidate.main_path] then
        matches[#matches + 1] = { info = candidate, buf = b }
      end
    end
  end
  if #matches == 1 then
    return matches[1].info, matches[1].buf
  end
  return nil, nil
end

local function record_compile_start()
  local info = resolve_event_main()
  if not info or not info.main_path then
    return
  end
  local qf = vim.fn.getqflist({ title = 1, changedtick = 1, id = 1 })
  state.pre_qf[info.main_path] = {
    title = qf.title or "",
    changedtick = qf.changedtick,
    id = qf.id,
  }
end

local function snapshot_from_qf(main_path, info, failed, all)
  local items = {}
  for _, item in ipairs(all.items or {}) do
    items[#items + 1] = {
      bufnr = item.bufnr,
      filename = item.filename,
      lnum = item.lnum,
      end_lnum = item.end_lnum,
      col = item.col,
      end_col = item.end_col,
      nr = item.nr,
      pattern = item.pattern,
      text = item.text,
      type = item.type,
      valid = item.valid,
      module = item.module,
      user_data = item.user_data,
    }
  end
  return {
    items = items,
    status = failed and "failed" or "success",
    parse_ok = true,
    root = info and info.root or vim.fn.fnamemodify(main_path, ":h"),
    title = all.title,
    qf_id = all.id,
    changedtick = all.changedtick,
    main_path = main_path,
  }
end

local function empty_snapshot(main_path, info, failed)
  return {
    items = {},
    status = failed and "failed" or "success",
    parse_ok = false,
    root = info and info.root or vim.fn.fnamemodify(main_path, ":h"),
    main_path = main_path,
  }
end

local function filter_layout(items)
  local filtered = {}
  for _, item in ipairs(items or {}) do
    local text = item.text or ""
    if not text:find("Underfull", 1, true) and not text:find("Overfull", 1, true) then
      filtered[#filtered + 1] = item
    end
  end
  return filtered
end

local function quickfix_open_on_warning()
  local raw = vim.g.vimtex_quickfix_open_on_warning
  if raw == nil then
    return true
  end
  return raw ~= 0
end

local function display_native_qf(items, failed)
  if #items == 0 then
    if not failed then
      local title = vim.fn.getqflist({ title = 1 }).title or ""
      if title:match("^VimTeX") then
        -- Only close a quickfix window when the current list is VimTeX's;
        -- never disturb unrelated tools' quickfix windows.
        local has_qf_win = false
        for _, info in ipairs(vim.fn.getwininfo()) do
          if info.quickfix == 1 then
            has_qf_win = true
            break
          end
        end
        if has_qf_win then
          pcall(vim.cmd, "silent! cclose")
        end
      end
    end
    return
  end

  local has_errors = false
  for _, item in ipairs(items) do
    if item.type == "E" then
      has_errors = true
      break
    end
  end
  local errors_or_warnings = has_errors or quickfix_open_on_warning()
  if not errors_or_warnings then
    return
  end
  local previous = vim.api.nvim_get_current_win()
  pcall(vim.cmd, "silent! botright cwindow")
  if vim.api.nvim_win_is_valid(previous) then
    pcall(vim.api.nvim_set_current_win, previous)
  end
end

local function show_compiler_output(compiled_buf)
  vim.schedule(function()
    local buf = compiled_buf
    if not buf or buf <= 0 or not vim.api.nvim_buf_is_valid(buf) then
      buf = vim.api.nvim_get_current_buf()
    end
    if not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    vim.api.nvim_buf_call(buf, function()
      if vim.fn.exists(":VimtexCompileOutput") == 2 then
        pcall(vim.cmd, "silent! VimtexCompileOutput")
      end
    end)
  end)
end

function M.show_native_fallback(failed, apply_layout_filter)
  local all = vim.fn.getqflist({ all = 1 })
  local items = all.items or {}
  if apply_layout_filter then
    items = filter_layout(items)
  end
  display_native_qf(items, failed == true)
end

local function handle_compile_complete(failed)
  local cur_buf = vim.api.nvim_get_current_buf()
  local info, source_buf = resolve_event_main()
  local main_path = info and info.main_path or nil
  local all = vim.fn.getqflist({ all = 1 })
  local title = all.title or ""
  local is_vimtex_list = title:match("^VimTeX") ~= nil
  local pre = main_path and state.pre_qf[main_path] or nil
  local stale = false
  if pre and all.id == pre.id and all.changedtick == pre.changedtick and title == pre.title then
    stale = true
  end
  local capture_valid = is_vimtex_list and not stale

  if not main_path then
    -- Unknown origin: never silently drop feedback. Treat like ordinary.
    vim.schedule(function()
      M.show_native_fallback(failed, true)
    end)
    return
  end

  local ctx = context.context_for_main(main_path, info)
  if ctx and ctx.is_uslegal then
    local snapshot
    if capture_valid then
      snapshot = snapshot_from_qf(main_path, info, failed, all)
      context.set_compile_snapshot(main_path, snapshot)
    else
      snapshot = empty_snapshot(main_path, info, failed)
      context.set_compile_snapshot(main_path, snapshot)
      if failed and #(all.items or {}) > 0 then
        -- VimTeX saw a stale non-empty quickfix list and therefore skipped its
        -- emergency output path; preserve access to the compiler log ourselves.
        show_compiler_output(source_buf or cur_buf)
      end
    end

    vim.schedule(function()
      local ok, err = xpcall(function()
        require("uslegal.trouble").handle_compile_result(main_path, snapshot)
      end, debug.traceback)
      if not ok then
        notify_error("USLEGAL diagnostics compilation routing failed", err)
        -- Ensure compiler feedback remains available even if routing failed.
        M.show_native_fallback(failed, false)
      end
    end)
    return
  end

  -- Ordinary LaTeX (or unreliable main doc): preserve existing behavior.
  local items = all.items or {}
  local filtered = filter_layout(items)
  if #filtered ~= #items then
    vim.fn.setqflist({}, "r", { items = filtered, title = all.title })
  end
  display_native_qf(filtered, failed)
end

function M.errors_toggle()
  local ctx = context.context_for_buf(0)
  if ctx and ctx.is_uslegal then
    require("uslegal.trouble").toggle_pane()
    return
  end
  local old_filters = vim.g.vimtex_quickfix_ignore_filters
  vim.g.vimtex_quickfix_ignore_filters = { "Underfull", "Overfull" }
  local ok, err = xpcall(function()
    vim.fn["vimtex#qf#toggle"]()
  end, debug.traceback)
  vim.g.vimtex_quickfix_ignore_filters = old_filters
  if not ok then
    notify_error("VimTeX errors toggle failed", err)
    pcall(vim.cmd, "silent! VimtexErrors")
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("uslegal.diagnostics.vimtex", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventCompileStarted",
    callback = function()
      safe_call("compile start handler", record_compile_start)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventCompiling",
    callback = function()
      safe_call("compile cycle handler", record_compile_start)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventCompileSuccess",
    callback = function()
      local ok, err = xpcall(function()
        handle_compile_complete(false)
      end, debug.traceback)
      if not ok then
        notify_error("USLEGAL diagnostics compile handler failed", err)
        M.show_native_fallback(false, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventCompileFailed",
    callback = function()
      local ok, err = xpcall(function()
        handle_compile_complete(true)
      end, debug.traceback)
      if not ok then
        notify_error("USLEGAL diagnostics compile handler failed", err)
        M.show_native_fallback(true, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventQuit",
    callback = function()
      safe_call("VimTeX quit handler", function()
        local info = context.vimtex_info(0)
        if info and info.main_path then
          state.pre_qf[info.main_path] = nil
        end
      end)
    end,
  })
end

M._internal = {
  state = state,
  filter_layout = filter_layout,
}

return M
