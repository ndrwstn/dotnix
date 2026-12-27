-- users/austin/nixvim/diagnostics/collect.lua
--
-- Collects stage-visible findings for one USLEGAL main document from:
--   * the VimTeX compilation snapshot (including layout findings),
--   * native Neovim diagnostics (LTeX+, Typos, TexLab, ChkTeX) restricted to
--     VimTeX project membership of the active main document.
--
-- Findings are never removed from their original producers. This module only
-- builds presentation records for Trouble and navigation.

local config = require("uslegal.config")
local policy = require("uslegal.policy")
local context = require("uslegal.context")

local M = {}

local SEVERITY = vim.diagnostic.severity

local producer_labels = {
  vimtex = "VimTeX",
  ltex = "LTeX+",
  typos = "Typos",
  chktex = "ChkTeX",
  texlab = "TexLab",
  unknown = "Diagnostic",
}

local function lower(s)
  return tostring(s or ""):lower()
end

local function infer_producer(source)
  local s = lower(source)
  if s == "" then
    return nil
  end
  if s:find("texlab", 1, true) then
    return "texlab"
  elseif s:find("ltex", 1, true) or s:find("languagetool", 1, true) then
    return "ltex"
  elseif s:find("typos", 1, true) then
    return "typos"
  elseif s:find("chktex", 1, true) then
    return "chktex"
  elseif s:find("vimtex", 1, true) then
    return "vimtex"
  end
  return nil
end

local function normalize_message(message)
  local text = lower(message)
  text = text:gsub("%s+", " ")
  text = text:gsub("^%s+", ""):gsub("%s+$", "")
  text = text:gsub("[%.%!]+$", "")
  return text
end

local function dedupe_key(record)
  return table.concat({
    record.filename or "",
    tostring(record.lnum or 0),
    normalize_message(record.message or ""),
  }, "|")
end

local function qf_filename(item, root, fallback)
  local name = item.filename
  if (not name or name == "") and item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_is_valid(item.bufnr) then
    name = vim.api.nvim_buf_get_name(item.bufnr)
  end
  if not name or name == "" then
    name = fallback
  end
  if not name or name == "" then
    return nil
  end
  if not name:match("^/") then
    name = (root or ".") .. "/" .. name
  end
  return context.canonical_path(name) or name
end

local function make_record(fields)
  fields.priority_rank = policy.rank(fields.priority)
  if fields.citation_rank == nil then
    fields.citation_rank = policy.citation_rank(fields.category)
  end
  if fields.citation_rank == nil and fields.section == "citation" then
    fields.citation_rank = 3
  end
  return fields
end

local function qf_records(ctx, snapshot, inventory, compiler_keys)
  local records = {}
  if not snapshot or type(snapshot.items) ~= "table" then
    return records
  end

  local merged = {}
  for _, item in ipairs(snapshot.items) do
    if item.valid == 0 then
      if #merged > 0 then
        local previous = merged[#merged]
        previous.text = (previous.text or "") .. "\n" .. (item.text or "")
      end
    else
      merged[#merged + 1] = vim.tbl_extend("force", {}, item)
    end
  end

  for _, item in ipairs(merged) do
    local message = item.text or ""
    if message ~= "" then
      local severity = policy.severity_from_qf_type(item.type)
      local category = policy.classify({
        producer = "vimtex",
        qf_type = item.type,
        severity = severity,
        message = message,
      })
      local section = policy.section_for(category, "vimtex")
      local priority = policy.priority(ctx.stage, category)
      if inventory or policy.is_visible(ctx.stage, category, inventory) then
        local filename = qf_filename(item, snapshot.root, ctx.main_path)
        local bufnr = nil
        if item.bufnr and item.bufnr > 0 and vim.api.nvim_buf_is_valid(item.bufnr) then
          bufnr = item.bufnr
        end
        local lnum = (item.lnum and item.lnum > 0) and item.lnum or 1
        local col = (item.col and item.col > 0) and (item.col - 1) or 0
        local end_lnum = item.end_lnum and item.end_lnum > 0 and item.end_lnum or nil
        local end_col = item.end_col and item.end_col > 0 and (item.end_col - 1) or nil
        local record = make_record({
          producer = "vimtex",
          source_label = producer_labels.vimtex,
          origin = "compiler",
          section = section,
          filename = filename,
          bufnr = bufnr,
          lnum = lnum,
          col = col,
          end_lnum = end_lnum,
          end_col = end_col,
          severity = severity,
          message = message,
          code = nil,
          qf_type = item.type,
          category = category,
          priority = priority,
          raw = { qf_item = item, snapshot_status = snapshot.status },
        })
        records[#records + 1] = record
        if not inventory then
          compiler_keys[dedupe_key(record)] = true
        end
      end
    end
  end
  return records
end

local function diagnostic_records(ctx, inventory, compiler_keys, belongs_cache)
  local records = {}
  local diagnostics = vim.diagnostic.get()
  for _, diagnostic in ipairs(diagnostics) do
    local bufnr = diagnostic.bufnr
    if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
      local belongs = belongs_cache[bufnr]
      if belongs == nil then
        belongs = context.buf_belongs(bufnr, ctx)
        belongs_cache[bufnr] = belongs
      end
      if belongs then
        local filename = context.canonical_path(vim.api.nvim_buf_get_name(bufnr))
        if filename then
          local producer = infer_producer(diagnostic.source)
          local category, resolved_producer = policy.classify({
            producer = producer,
            source = diagnostic.source,
            code = diagnostic.code,
            message = diagnostic.message,
            severity = diagnostic.severity,
          })
          resolved_producer = resolved_producer or "unknown"
          local section = policy.section_for(category, resolved_producer)
          local priority = policy.priority(ctx.stage, category)
          if inventory or policy.is_visible(ctx.stage, category, inventory) then
            local label = diagnostic.source
            if not label or label == "" then
              label = producer_labels[resolved_producer] or producer_labels.unknown
            end
            local record = make_record({
              producer = resolved_producer,
              source_label = label,
              origin = "diagnostic",
              section = section,
              filename = filename,
              bufnr = bufnr,
              lnum = (diagnostic.lnum or 0) + 1,
              col = diagnostic.col or 0,
              end_lnum = diagnostic.end_lnum and (diagnostic.end_lnum + 1) or nil,
              end_col = diagnostic.end_col,
              severity = diagnostic.severity or SEVERITY.WARN,
              message = diagnostic.message or "",
              code = diagnostic.code,
              qf_type = nil,
              category = category,
              priority = priority,
              raw = { diagnostic = diagnostic },
            })

            local duplicate = false
            if not inventory and resolved_producer == "texlab" and compiler_keys[dedupe_key(record)] then
              duplicate = true
            end
            if not duplicate then
              records[#records + 1] = record
            end
          end
        end
      end
    end
  end
  return records
end

-- Gather presentation records for a USLEGAL context.
-- opts.inventory = true disables stage suppression and duplicate removal.
function M.gather(ctx, opts)
  opts = opts or {}
  local inventory = opts.inventory == true
  if not ctx or not ctx.is_uslegal then
    return {}
  end

  local records = {}
  local compiler_keys = {}
  local belongs_cache = {}

  local snapshot = context.get_compile_snapshot(ctx.main_path)
  vim.list_extend(records, qf_records(ctx, snapshot, inventory, compiler_keys))
  vim.list_extend(records, diagnostic_records(ctx, inventory, compiler_keys, belongs_cache))
  return records
end

function M.split_by_section(records)
  local sections = {}
  for _, name in ipairs(config.section_order or {}) do
    sections[name] = {}
  end
  for _, record in ipairs(records) do
    local name = record.section
    if not name or not sections[name] then
      -- Unrecognized/missing section falls back to a visible section rather
      -- than dropping the record.
      name = "technical"
      record.section = name
    end
    sections[name][#sections[name] + 1] = record
  end
  return sections
end

function M.to_trouble_items(records)
  local Item = require("trouble.item")
  local items = {}
  for _, record in ipairs(records) do
    items[#items + 1] = Item.new({
      source = "uslegal",
      filename = record.filename,
      pos = { record.lnum, record.col },
      end_pos = record.end_lnum and { record.end_lnum, record.end_col or record.col } or nil,
      severity = record.severity,
      item = record,
      priority_rank = record.priority_rank,
      citation_rank = record.citation_rank,
      origin = record.origin,
      section = record.section,
      category = record.category,
      -- Display the human-readable source label (e.g. VimTeX, LTeX+, or the
      -- complete nvim-lint source like "[typos] typo"); the internal producer
      -- identity remains available in the underlying record.
      producer = record.source_label or record.producer,
      message = record.message,
      code = record.code,
      lnum = record.lnum,
      col = record.col,
    })
  end
  return items
end

M._internal = {
  normalize_message = normalize_message,
  dedupe_key = dedupe_key,
  infer_producer = infer_producer,
}

return M
