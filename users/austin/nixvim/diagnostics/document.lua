-- users/austin/nixvim/diagnostics/document.lua
--
-- Pure Lua (no Neovim/VimTeX dependency) USLEGAL document identification.
-- Recognizes only the configured USLEGAL classes and extracts the writing
-- stage from \documentclass[...]{class} using bounded preamble parsing.

local config = require("uslegal.config")

local M = {}

M.MAX_PREAMBLE_LINES = config.max_preamble_lines
M.MAX_PREAMBLE_BYTES = config.max_preamble_bytes

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Remove TeX comments while respecting escaped percent signs. An unescaped %
-- (preceded by an even number of backslashes) starts a comment.
local function strip_comments(text)
  local out = {}
  local start = 1
  while start <= #text + 1 do
    local nl = text:find("\n", start, true)
    local line = nl and text:sub(start, nl - 1) or text:sub(start)
    local cut = nil
    local i = 1
    while i <= #line do
      if line:sub(i, i) == "%" then
        local bs = 0
        local j = i - 1
        while j >= 1 and line:sub(j, j) == "\\" do
          bs = bs + 1
          j = j - 1
        end
        if bs % 2 == 0 then
          cut = i - 1
          break
        end
      end
      i = i + 1
    end
    out[#out + 1] = cut and line:sub(1, cut) or line
    if not nl then
      break
    end
    start = nl + 1
  end
  return table.concat(out, "\n")
end

local function source_lines(source)
  if type(source) == "table" then
    return source
  end
  local lines = {}
  local text = tostring(source or "")
  for line in (text .. "\n"):gmatch("(.-)\n") do
    lines[#lines + 1] = line
  end
  return lines
end

-- Bound work to the beginning of the document and stop at \begin{document}.
local function preamble_lines(source)
  local lines = source_lines(source)
  local kept = {}
  local bytes = 0
  local max_lines = math.min(#lines, M.MAX_PREAMBLE_LINES)
  for i = 1, max_lines do
    local line = lines[i]
    if bytes + #line > M.MAX_PREAMBLE_BYTES then
      break
    end
    bytes = bytes + #line + 1
    kept[#kept + 1] = line
  end
  local text = strip_comments(table.concat(kept, "\n"))
  local begin_start = text:find("\\begin%s*{document}")
  if begin_start then
    text = text:sub(1, begin_start - 1)
  end
  return text
end

local function skip_ws(text, pos)
  while pos <= #text and text:sub(pos, pos):match("%s") do
    pos = pos + 1
  end
  return pos
end

-- Scan balanced delimiters. Returns inner text and index after the closing
-- delimiter, or nil if unterminated.
local function scan_braced(text, pos)
  if text:sub(pos, pos) ~= "{" then
    return nil
  end
  local depth = 1
  local i = pos + 1
  while i <= #text do
    local c = text:sub(i, i)
    if c == "{" then
      depth = depth + 1
    elseif c == "}" then
      depth = depth - 1
      if depth == 0 then
        return text:sub(pos + 1, i - 1), i + 1
      end
    end
    i = i + 1
  end
  return nil
end

-- Scan class options. Braces inside options may contain commas, '=', or ']'
-- and must not terminate the option group; nested brackets are tracked too.
local function scan_options(text, pos)
  if text:sub(pos, pos) ~= "[" then
    return nil
  end
  local brace_depth = 0
  local bracket_depth = 1
  local i = pos + 1
  while i <= #text do
    local c = text:sub(i, i)
    if c == "{" then
      brace_depth = brace_depth + 1
    elseif c == "}" then
      if brace_depth > 0 then
        brace_depth = brace_depth - 1
      end
    elseif brace_depth == 0 then
      if c == "[" then
        bracket_depth = bracket_depth + 1
      elseif c == "]" then
        bracket_depth = bracket_depth - 1
        if bracket_depth == 0 then
          return text:sub(pos + 1, i - 1), i + 1
        end
      end
    end
    i = i + 1
  end
  return nil
end

-- Locate and parse the first real \documentclass declaration.
local function find_documentclass(text)
  local init = 1
  while true do
    local s, e = text:find("\\documentclass", init, true)
    if not s then
      return nil
    end
    init = e + 1

    local prev = s > 1 and text:sub(s - 1, s - 1) or ""
    local nextc = text:sub(e + 1, e + 1)
    local escaped = prev == "\\"
    local command_continues = nextc ~= "" and nextc:match("[%a@]") ~= nil
    if not escaped and not command_continues then
      local pos = skip_ws(text, e + 1)
      local options_string = ""
      local options_ok = true
      if text:sub(pos, pos) == "[" then
        local content, next_pos = scan_options(text, pos)
        if content == nil then
          options_ok = false
        else
          options_string = content
          pos = skip_ws(text, next_pos)
        end
      end
      if options_ok and text:sub(pos, pos) == "{" then
        local class_content, next_pos = scan_braced(text, pos)
        if class_content then
          local class_name = trim(class_content)
          if class_name ~= "" then
            return {
              class = class_name,
              options = options_string,
              next_pos = next_pos,
            }
          end
        end
      end
    end
  end
end

local function split_top_level(text, sep)
  local items = {}
  local depth = 0
  local start = 1
  for i = 1, #text do
    local c = text:sub(i, i)
    if c == "{" then
      depth = depth + 1
    elseif c == "}" and depth > 0 then
      depth = depth - 1
    elseif c == sep and depth == 0 then
      items[#items + 1] = text:sub(start, i - 1)
      start = i + 1
    end
  end
  items[#items + 1] = text:sub(start)
  return items
end

local function strip_outer_braces(value)
  local v = trim(value)
  while v:sub(1, 1) == "{" and v:sub(-1) == "}" do
    -- Verify the first brace closes at the end (not earlier).
    local depth = 0
    local closes_early = false
    for i = 1, #v do
      local c = v:sub(i, i)
      if c == "{" then
        depth = depth + 1
      elseif c == "}" then
        depth = depth - 1
        if depth == 0 and i < #v then
          closes_early = true
          break
        end
      end
    end
    if closes_early then
      break
    end
    v = trim(v:sub(2, #v - 1))
  end
  return v
end

-- Parse options into key/value pairs, handling top-level commas and braces.
function M.parse_options(options_string)
  local opts = {}
  if not options_string or options_string == "" then
    return opts
  end
  for _, item in ipairs(split_top_level(options_string, ",")) do
    local entry = trim(item)
    if entry ~= "" then
      local eq = nil
      local depth = 0
      for i = 1, #entry do
        local c = entry:sub(i, i)
        if c == "{" then
          depth = depth + 1
        elseif c == "}" and depth > 0 then
          depth = depth - 1
        elseif c == "=" and depth == 0 then
          eq = i
          break
        end
      end
      if eq then
        local key = trim(entry:sub(1, eq - 1))
        local value = strip_outer_braces(entry:sub(eq + 1))
        if key ~= "" then
          opts[key:lower()] = value
        end
      else
        opts[entry:lower()] = "true"
      end
    end
  end
  return opts
end

-- Identify a document from source text or a list of lines.
-- Returns:
--   { is_uslegal = false, ... } for non-USLEGAL/unknown classes
--   { is_uslegal = true, class = ..., stage = "rough"|"review"|"proof"|
--     "final"|"unknown", stage_known = boolean, ... } for USLEGAL classes
function M.identify(source)
  local preamble = preamble_lines(source)
  if preamble == "" then
    return { is_uslegal = false, reason = "no_preamble" }
  end
  local declaration = find_documentclass(preamble)
  if not declaration then
    return { is_uslegal = false, reason = "no_documentclass" }
  end
  local class_name = declaration.class
  if not config.document_classes[class_name] then
    return {
      is_uslegal = false,
      class = class_name,
      reason = "unrecognized_class",
    }
  end

  local options = M.parse_options(declaration.options)
  local version = options.version
  if version == nil then
    return {
      is_uslegal = true,
      class = class_name,
      stage = config.default_stage,
      stage_known = true,
      reason = "default_stage",
    }
  end

  local stage_set = {}
  for _, stage in ipairs(config.stages) do
    stage_set[stage] = true
  end
  if stage_set[version] then
    return {
      is_uslegal = true,
      class = class_name,
      stage = version,
      stage_known = true,
      reason = "explicit_stage",
    }
  end

  local dynamic = version == "" or version:find("\\", 1, true) ~= nil or version:find("#", 1, true) ~= nil
  return {
    is_uslegal = true,
    class = class_name,
    stage = "unknown",
    stage_known = false,
    raw_version = version,
    reason = dynamic and "dynamic_version" or "unknown_version",
  }
end

return M
