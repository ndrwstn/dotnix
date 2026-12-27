-- users/austin/nixvim/diagnostics/context.lua
--
-- Per-main-document USLEGAL context: main-document resolution through VimTeX,
-- stage detection from the real main source (loaded buffer preferred), project
-- membership, caching/invalidation, and per-document compilation snapshots.
-- No directory scanning and no TeX execution are performed here.

local config = require("uslegal.config")
local document = require("uslegal.document")

local M = {}

local state = {
  parsed = {}, -- main_path -> { key, result, context, info }
  main_infos = {}, -- main_path -> last resolved vimtex info
  snapshots = {}, -- main_path -> latest VimTeX compilation snapshot
  listeners = {},
  pending_text_mains = {},
  text_timer = nil,
  warned = false,
}

local function safe_call(what, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if not ok then
    if not state.warned then
      state.warned = true
      vim.schedule(function()
        vim.notify("USLEGAL diagnostics " .. what .. " error: " .. tostring(err), vim.log.levels.ERROR)
      end)
    end
  end
end

local function normalize_path(path)
  return vim.fs.normalize(path)
end

-- Canonical filesystem identity used for project matching and cache keys.
function M.canonical_path(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local abs = vim.fn.fnamemodify(path, ":p")
  local real = vim.uv.fs_realpath(abs)
  return normalize_path(real or abs)
end

local function find_buffer_by_path(path)
  if not path or path == "" then
    return nil
  end
  local bufnr = vim.fn.bufnr(path)
  if bufnr and bufnr > 0 and vim.api.nvim_buf_is_valid(bufnr) then
    local name = vim.api.nvim_buf_get_name(bufnr)
    if M.canonical_path(name) == path then
      return bufnr
    end
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" and M.canonical_path(name) == path then
        return b
      end
    end
  end
  return nil
end

local function is_tex_like(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local ft = vim.bo[bufnr].filetype
  if ft == "tex" or ft == "plaintex" or ft == "latex" then
    return true
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  return name ~= "" and name:lower():match("%.tex$") ~= nil
end

local function read_buffer_lines(bufnr)
  local count = vim.api.nvim_buf_line_count(bufnr)
  local last = math.min(count, document.MAX_PREAMBLE_LINES)
  if last <= 0 then
    return {}
  end
  return vim.api.nvim_buf_get_lines(bufnr, 0, last, false)
end

local function get_vimtex_state(bufnr)
  if not bufnr or bufnr <= 0 or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local ok, vtex = pcall(function()
    return vim.b[bufnr].vimtex
  end)
  if ok and type(vtex) == "table" then
    return vtex
  end
  return nil
end

local function buffer_document_identification(bufnr)
  if not is_tex_like(bufnr) then
    return nil
  end
  local result = document.identify(read_buffer_lines(bufnr))
  if not result.is_uslegal then
    return nil
  end
  local name = M.canonical_path(vim.api.nvim_buf_get_name(bufnr))
  if not name then
    return nil
  end
  return result, name
end

-- Resolve VimTeX project information for a buffer. When allow_buffer_parse is
-- true, a standalone buffer with a recognized USLEGAL \documentclass can be
-- identified even before VimTeX initialization has completed.
local function resolve_info(bufnr, allow_buffer_parse)
  local info = nil
  local vtex = get_vimtex_state(bufnr)
  if vtex and type(vtex.tex) == "string" and vtex.tex ~= "" then
    local main_path = M.canonical_path(vtex.tex)
    local root_path = vtex.root
    if type(root_path) ~= "string" or root_path == "" then
      root_path = vim.fn.fnamemodify(vtex.tex, ":h")
    end
    local parser = vtex.main_parser or ""
    local reliable = parser ~= ""
      and parser ~= "fallback current file"
      and parser ~= "cls/sty file"
      and parser ~= "bib file"
    info = {
      main_path = main_path,
      root = M.canonical_path(root_path),
      main_parser = parser,
      reliable = reliable,
      vtex = vtex,
      buffer = bufnr,
    }
  end

  if allow_buffer_parse and (not info or not info.reliable) then
    local result, name = buffer_document_identification(bufnr)
    if result then
      local root = M.canonical_path(vim.fn.fnamemodify(name, ":h"))
      return {
        main_path = name,
        root = root,
        main_parser = info and info.main_parser or "buffer",
        reliable = true,
        vtex = info and info.vtex or vtex,
        buffer = bufnr,
        standalone_result = result,
      }
    end
  end
  return info
end

function M.vimtex_info(bufnr)
  bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
  return resolve_info(bufnr, true)
end

local function read_vimtex_sources(info, refresh_sources)
  local vtex = info and info.vtex
  if type(vtex) ~= "table" then
    return nil
  end
  if vtex.get_sources ~= nil then
    local ok, sources = pcall(vtex.get_sources, { refresh = refresh_sources })
    if ok and type(sources) == "table" then
      return sources
    end
  end
  if type(vtex.sources) == "table" then
    return vtex.sources
  end
  local buf = info.buffer
  if buf and vim.api.nvim_buf_is_valid(buf) then
    local expr = refresh_sources and "b:vimtex.get_sources({'refresh': v:true})" or "b:vimtex.get_sources()"
    local ok, sources = pcall(function()
      return vim.api.nvim_buf_call(buf, function()
        return vim.fn.eval(expr)
      end)
    end)
    if ok and type(sources) == "table" then
      return sources
    end
  end
  return nil
end

local function build_file_set(info, refresh_sources)
  local files = {}
  local order = {}
  local main_path = info.main_path
  if main_path then
    files[main_path] = true
    order[#order + 1] = main_path
  end
  local sources = read_vimtex_sources(info, refresh_sources)
  for _, rel in ipairs(sources or {}) do
    if type(rel) == "string" and rel ~= "" then
      local path = rel
      if not path:match("^/") then
        path = (info.root or ".") .. "/" .. path
      end
      local canon = M.canonical_path(path)
      if canon and not files[canon] then
        files[canon] = true
        order[#order + 1] = canon
      end
    end
  end
  return files, order
end

local function read_main_source(main_path)
  local bufnr = find_buffer_by_path(main_path)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
    local key = "b:" .. bufnr .. ":" .. vim.api.nvim_buf_get_changedtick(bufnr)
    return key, document.identify(read_buffer_lines(bufnr))
  end

  local stat = vim.uv.fs_stat(main_path)
  if not stat then
    return "missing", { is_uslegal = false, reason = "missing_main" }
  end
  local key = ("f:%d:%d:%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
  local ok, lines = pcall(vim.fn.readfile, main_path, "", document.MAX_PREAMBLE_LINES)
  if not ok or type(lines) ~= "table" then
    return key, { is_uslegal = false, reason = "unreadable_main" }
  end
  return key, document.identify(lines)
end

local function context_signature(ctx)
  if not ctx then
    return "none"
  end
  local files = {}
  for path in pairs(ctx.files or {}) do
    files[#files + 1] = path
  end
  table.sort(files)
  return table.concat({
    ctx.is_uslegal and "1" or "0",
    ctx.stage or "",
    ctx.stage_known and "1" or "0",
    ctx.class or "",
    table.concat(files, ","),
  }, "|")
end

local function notify(main_path, old_ctx, new_ctx)
  if context_signature(old_ctx) == context_signature(new_ctx) then
    return
  end
  for _, listener in ipairs(state.listeners) do
    local ok, err = pcall(listener, main_path, old_ctx, new_ctx)
    if not ok then
      vim.schedule(function()
        vim.notify("USLEGAL diagnostics listener error: " .. tostring(err), vim.log.levels.ERROR)
      end)
    end
  end
end

local function build_context(info, refresh_sources, result)
  if not result or not result.is_uslegal then
    return nil
  end
  local files, order = build_file_set(info, refresh_sources)
  return {
    is_uslegal = true,
    main_path = info.main_path,
    root = info.root,
    class = result.class,
    stage = result.stage,
    stage_known = result.stage_known == true,
    stage_reason = result.reason,
    raw_version = result.raw_version,
    files = files,
    source_order = order,
  }
end

local function cached_source_key(main_path)
  local bufnr = find_buffer_by_path(main_path)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
    return "b:" .. bufnr .. ":" .. vim.api.nvim_buf_get_changedtick(bufnr)
  end
  local stat = vim.uv.fs_stat(main_path)
  if not stat then
    return "missing"
  end
  return ("f:%d:%d:%d"):format(stat.mtime.sec, stat.mtime.nsec, stat.size)
end

local function update_context(info, refresh_sources)
  if not info or not info.main_path then
    return nil
  end
  local main_path = info.main_path
  state.main_infos[main_path] = info
  local cached = state.parsed[main_path]

  if cached and not refresh_sources then
    local key = cached_source_key(main_path)
    if key == cached.key then
      return cached.context
    end
  end

  local key, result
  if cached and cached.result then
    local current_key = cached_source_key(main_path)
    if current_key == cached.key then
      key, result = cached.key, cached.result
    else
      key, result = read_main_source(main_path)
    end
  else
    key, result = read_main_source(main_path)
  end
  local ctx = build_context(info, refresh_sources, result)

  local old_ctx = cached and cached.context or nil
  local old_sig = context_signature(old_ctx)
  state.parsed[main_path] = {
    key = key,
    result = result,
    context = ctx,
  }
  if old_sig ~= context_signature(ctx) then
    notify(main_path, old_ctx, ctx)
  end
  return ctx
end

function M.context_for_buf(bufnr)
  bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return nil
  end
  local info = resolve_info(bufnr, true)
  if not info or not info.main_path or not info.reliable then
    return nil
  end
  return update_context(info, false)
end

-- Used by compilation handlers and TexLab diagnostics for a known main path.
function M.context_for_main(main_path, info)
  local canon = M.canonical_path(main_path)
  if not canon then
    return nil
  end
  if info then
    info.main_path = canon
    if not info.root then
      info.root = M.canonical_path(vim.fn.fnamemodify(canon, ":h"))
    end
  else
    info = state.main_infos[canon]
      or {
        main_path = canon,
        root = M.canonical_path(vim.fn.fnamemodify(canon, ":h")),
        main_parser = "path",
        reliable = true,
        sources = {},
        vtex = nil,
        buffer = nil,
      }
  end
  return update_context(info, false)
end

function M.context_for_path(path)
  local canon = M.canonical_path(path)
  if not canon then
    return nil
  end
  local bufnr = find_buffer_by_path(canon)
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_is_loaded(bufnr) then
    local ctx = M.context_for_buf(bufnr)
    if ctx then
      return ctx
    end
  end

  for main_path, entry in pairs(state.parsed) do
    local ctx = entry.context
    if ctx and ctx.is_uslegal and (main_path == canon or ctx.files[canon]) then
      return ctx
    end
  end

  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local info = resolve_info(b, false)
      if info and info.main_path and info.reliable and info.main_path ~= canon then
        local ctx = update_context(info, false)
        if ctx and (ctx.main_path == canon or ctx.files[canon]) then
          return ctx
        end
      end
    end
  end

  local info = {
    main_path = canon,
    root = M.canonical_path(vim.fn.fnamemodify(canon, ":h")),
    main_parser = "path",
    reliable = true,
    sources = {},
    vtex = nil,
    buffer = nil,
  }
  return update_context(info, false)
end

function M.buf_belongs(bufnr, ctx)
  if not ctx or not ctx.is_uslegal then
    return false
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local name = M.canonical_path(vim.api.nvim_buf_get_name(bufnr))
  if name and (name == ctx.main_path or ctx.files[name]) then
    return true
  end
  local info = resolve_info(bufnr, false)
  return info ~= nil and info.main_path == ctx.main_path
end

function M.is_uslegal_buffer(bufnr)
  return M.context_for_buf(bufnr) ~= nil
end

function M.safe_is_uslegal_buffer(bufnr)
  local ok, result = xpcall(function()
    return M.is_uslegal_buffer(bufnr)
  end, debug.traceback)
  if not ok then
    if not state.warned then
      state.warned = true
      vim.schedule(function()
        vim.notify("USLEGAL diagnostics: document detection error: " .. tostring(result), vim.log.levels.ERROR)
      end)
    end
    return false
  end
  return result
end

function M.get_context_by_main(main_path)
  local canon = M.canonical_path(main_path)
  if not canon then
    return nil
  end
  local entry = state.parsed[canon]
  return entry and entry.context or nil
end

function M.on_change(fn)
  state.listeners[#state.listeners + 1] = fn
end

-- Compilation snapshot storage (captured by vimtex.lua).
function M.set_compile_snapshot(main_path, snapshot)
  local canon = M.canonical_path(main_path)
  if canon then
    state.snapshots[canon] = snapshot
  end
end

function M.get_compile_snapshot(main_path)
  local canon = M.canonical_path(main_path)
  return canon and state.snapshots[canon] or nil
end

function M.clear_compile_snapshot(main_path)
  local canon = M.canonical_path(main_path)
  if canon then
    state.snapshots[canon] = nil
  end
end

local function refresh_main(main_path, refresh_sources)
  local canon = M.canonical_path(main_path) or main_path
  local info = state.main_infos[canon]
  if not info then
    info = {
      main_path = canon,
      root = M.canonical_path(vim.fn.fnamemodify(canon, ":h")),
      main_parser = "path",
      reliable = true,
      sources = {},
      vtex = nil,
      buffer = nil,
    }
    state.main_infos[canon] = info
  end
  return update_context(info, refresh_sources == true)
end

local function on_write(bufnr)
  local path = M.canonical_path(vim.api.nvim_buf_get_name(bufnr))
  local info = resolve_info(bufnr, true)
  local mains = {}
  if info and info.main_path then
    mains[info.main_path] = true
    if info.reliable then
      state.main_infos[info.main_path] = info
    end
  end
  if path then
    for main_path, entry in pairs(state.parsed) do
      if main_path == path or (entry.context and entry.context.files and entry.context.files[path]) then
        mains[main_path] = true
      end
    end
  end
  for main_path in pairs(mains) do
    if state.main_infos[main_path] then
      state.parsed[main_path] = nil
      refresh_main(main_path, true)
    end
  end
end

local function flush_text_refreshes()
  state.text_timer = nil
  local pending = state.pending_text_mains
  state.pending_text_mains = {}
  for main_path in pairs(pending) do
    state.parsed[main_path] = nil
    refresh_main(main_path, false)
  end
end

local function schedule_text_refresh(bufnr)
  bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
  local info = resolve_info(bufnr, false)
  local main_path = info and info.main_path
  if not main_path then
    return
  end
  local current_path = M.canonical_path(vim.api.nvim_buf_get_name(bufnr))
  if current_path ~= main_path then
    -- Editing an included file cannot change the main document's stage.
    return
  end
  local cursor = vim.api.nvim_win_get_cursor(0)
  if cursor[1] > config.preamble_edit_recheck_lines then
    return
  end
  state.pending_text_mains[main_path] = true
  if not state.text_timer then
    state.text_timer = vim.defer_fn(flush_text_refreshes, 250)
  end
end

local function on_vimtex_quit()
  local info = resolve_info(vim.api.nvim_get_current_buf(), false)
  if not info or not info.main_path then
    return
  end
  local main_path = info.main_path
  local old_ctx = state.parsed[main_path] and state.parsed[main_path].context or nil
  state.parsed[main_path] = nil
  state.main_infos[main_path] = nil
  state.snapshots[main_path] = nil
  state.pending_text_mains[main_path] = nil
  notify(main_path, old_ctx, nil)
end

local function prune_stale()
  local live_mains = {}
  local live_paths = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_is_loaded(b) then
      local name = M.canonical_path(vim.api.nvim_buf_get_name(b))
      if name then
        live_paths[name] = true
      end
      local info = resolve_info(b, false)
      if info and info.main_path then
        live_mains[info.main_path] = true
      end
    end
  end
  local to_remove = {}
  for main_path, entry in pairs(state.parsed) do
    local ctx = entry.context
    if not live_mains[main_path] then
      local keep = live_paths[main_path] == true
      if not keep and ctx then
        for path in pairs(ctx.files or {}) do
          if live_paths[path] then
            keep = true
            break
          end
        end
      end
      if not keep then
        to_remove[#to_remove + 1] = { main_path = main_path, ctx = ctx }
      end
    end
  end
  for _, item in ipairs(to_remove) do
    state.parsed[item.main_path] = nil
    state.main_infos[item.main_path] = nil
    state.snapshots[item.main_path] = nil
    notify(item.main_path, item.ctx, nil)
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("uslegal.diagnostics.context", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufReadPost" }, {
    group = group,
    callback = function(args)
      safe_call("context refresh", function()
        M.context_for_buf(args.buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args)
      safe_call("save refresh", function()
        on_write(args.buf)
      end)
    end,
  })
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group = group,
    callback = function()
      safe_call("text refresh scheduling", function()
        schedule_text_refresh(0)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventInitPost",
    callback = function()
      local info = resolve_info(vim.api.nvim_get_current_buf(), true)
      if info and info.main_path and info.reliable then
        state.main_infos[info.main_path] = info
        state.parsed[info.main_path] = nil
        refresh_main(info.main_path, true)
      end
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "VimtexEventQuit",
    callback = function()
      safe_call("VimTeX quit cleanup", on_vimtex_quit)
    end,
  })
  vim.api.nvim_create_autocmd({ "BufWipeout", "BufDelete" }, {
    group = group,
    callback = function()
      vim.schedule(function()
        safe_call("stale state cleanup", prune_stale)
      end)
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      if state.text_timer then
        pcall(vim.fn.timer_stop, state.text_timer)
        state.text_timer = nil
      end
    end,
  })
end

-- Internal helpers exposed for focused tests.
M._internal = {
  refresh_main = refresh_main,
  prune_stale = prune_stale,
  reset = function()
    state.parsed = {}
    state.main_infos = {}
    state.snapshots = {}
    state.pending_text_mains = {}
    state.warned = false
  end,
  get_state = function()
    return state
  end,
}

return M
