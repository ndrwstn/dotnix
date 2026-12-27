-- users/austin/nixvim/diagnostics/policy.lua
--
-- Pure Lua stage-aware classification and presentation priority logic.
-- Original diagnostic severity/source/code remain untouched; this module
-- only assigns editorial categories and priorities for presentation.

local config = require("uslegal.config")

local M = {}

local ERROR = 1
local WARN = 2
local INFO = 3
local HINT = 4

local function lower(s)
  return tostring(s or ""):lower()
end

local function code_string(code)
  if code == nil then
    return ""
  end
  if type(code) == "table" then
    if code.value ~= nil then
      return tostring(code.value)
    end
    if code.id ~= nil then
      return tostring(code.id)
    end
    return ""
  end
  return tostring(code)
end

local function matches_any(text, patterns)
  for _, pattern in ipairs(patterns or {}) do
    if text:find(pattern) then
      return true
    end
  end
  return false
end

local function stage_known(stage)
  return stage ~= nil and stage ~= "unknown" and config.policy[stage] ~= nil
end

-- Return importance of a category for a stage. For an unknown stage we use
-- a comprehensive conservative fallback: display everything and order each
-- category by its most urgent priority across known stages.
function M.priority(stage, category)
  category = category or "unknown"
  if stage_known(stage) then
    local policy = config.policy[stage]
    return policy[category] or policy.unknown or "ATTENTION"
  end
  local best = nil
  for _, s in ipairs(config.stages) do
    local policy = config.policy[s]
    local value = policy[category] or policy.unknown or "ATTENTION"
    local rank = config.priority_rank[value] or config.priority_rank.ATTENTION
    if not best or rank < best.rank then
      best = { priority = value, rank = rank }
    end
  end
  return best and best.priority or "ATTENTION"
end

-- Whether a finding is visible in the ordinary stage-aware view.
-- The comprehensive inventory always shows everything.
function M.is_visible(stage, category, inventory)
  if inventory then
    return true
  end
  if not stage_known(stage) then
    -- Unknown/unreliable stage: comprehensive fallback, show everything.
    return true
  end
  return M.priority(stage, category) ~= "DEFERRED"
end

function M.rank(priority)
  return config.priority_rank[priority] or config.priority_rank.ATTENTION
end

function M.section_for(category, producer)
  if config.writing_categories[category] then
    return "writing"
  end
  if producer == "ltex" or producer == "typos" then
    return "writing"
  end
  if producer == "vimtex" then
    return "compilation"
  end
  return "technical"
end

local function classify_ltex(input, msg_l, code_l)
  local overrides = config.ltex.rule_categories
  if overrides[code_l] then
    return overrides[code_l]
  end
  local raw_code = code_string(input.code)
  if raw_code ~= "" and overrides[raw_code] then
    return overrides[raw_code]
  end
  if matches_any(code_l, config.ltex.spelling_codes) or matches_any(msg_l, config.ltex.spelling_messages) then
    return "spelling"
  end
  if matches_any(code_l, config.ltex.style_codes) then
    return "style"
  end
  if matches_any(code_l, config.ltex.punctuation_codes) or matches_any(msg_l, config.ltex.punctuation_messages) then
    return "punctuation"
  end
  -- Insufficiently reliable classification: ordinary prose feedback.
  return "grammar"
end

local function classify_vimtex(input, msg_l)
  local patterns = config.compiler_patterns
  local severity = input.severity
  local qf_type = input.qf_type
  local is_error = severity == ERROR or qf_type == "E" or qf_type == "e"

  if matches_any(msg_l, patterns.missing_file) then
    return "missing_file"
  end
  if matches_any(msg_l, patterns.undefined_command) then
    return "undefined_command"
  end

  -- Actual compilation errors are always critical; never reclassify an error
  -- into a deferred category just because its message mentions a deferred
  -- subject (placeholder, agent citation, layout, etc.).
  if is_error then
    if msg_l:find("uslegal", 1, true) then
      return "uslegal_error"
    end
    return "compilation_error"
  end

  if matches_any(msg_l, patterns.font_glyph) then
    return "font_glyph"
  end
  if matches_any(msg_l, patterns.overfull) then
    return "overfull"
  end
  if matches_any(msg_l, patterns.underfull) then
    return "underfull"
  end
  if matches_any(msg_l, patterns.unfinished_placeholders) then
    return "unfinished_placeholders"
  end
  if matches_any(msg_l, patterns.agent_citations) then
    return "agent_citations"
  end
  if matches_any(msg_l, patterns.missing_exhibits) then
    return "missing_exhibits"
  end
  if matches_any(msg_l, patterns.unresolved_references) then
    return "unresolved_references"
  end

  if severity == INFO or severity == HINT or qf_type == "I" or qf_type == "N" then
    return "compiler_info"
  end
  if severity == WARN or qf_type == "W" or qf_type == "w" then
    return "compiler_warning"
  end
  return "compiler_warning"
end

local function classify_texlab(input, msg_l, code)
  local patterns = config.compiler_patterns
  if
    code == tostring(config.texlab.undefined_label_code) or code == tostring(config.texlab.undefined_citation_code)
  then
    return "unresolved_references"
  end
  if matches_any(msg_l, patterns.missing_exhibits) then
    return "missing_exhibits"
  end
  if matches_any(msg_l, patterns.missing_file) then
    return "missing_file"
  end
  if matches_any(msg_l, patterns.unresolved_references) then
    return "unresolved_references"
  end
  return "texlab_structural"
end

-- Classify a diagnostic-like record. Expected fields:
--   producer: "vimtex"|"ltex"|"typos"|"chktex"|"texlab"|nil (derived from source)
--   source, code, message, severity, qf_type
function M.classify(input)
  input = input or {}
  local producer = input.producer
  local source_l = lower(input.source)
  if not producer or producer == "" then
    if source_l:find("texlab", 1, true) then
      producer = "texlab"
    elseif source_l:find("ltex", 1, true) or source_l:find("languagetool", 1, true) then
      producer = "ltex"
    elseif source_l:find("typos", 1, true) then
      producer = "typos"
    elseif source_l:find("chktex", 1, true) then
      producer = "chktex"
    elseif source_l:find("vimtex", 1, true) then
      producer = "vimtex"
    end
  end

  local msg_l = lower(input.message)
  local code = code_string(input.code)
  local code_l = lower(code)

  if producer == "vimtex" then
    return classify_vimtex(input, msg_l), producer
  elseif producer == "ltex" then
    return classify_ltex(input, msg_l, code_l), producer
  elseif producer == "typos" then
    return "mechanical_typos", producer
  elseif producer == "chktex" then
    local override = config.chktex.category_overrides[code]
    return override or "chktex", producer
  elseif producer == "texlab" then
    return classify_texlab(input, msg_l, code), producer
  end
  return "unknown", producer or "unknown"
end

local function matches_citation_false_positive(diagnostic)
  local code = code_string(diagnostic.code)
  return code == tostring(config.texlab.undefined_citation_code)
    and diagnostic.message == config.texlab.undefined_citation_message
end

-- Narrow USLEGAL TexLab citation suppression: only code 11 with the exact
-- observed "Undefined reference" message. Code 10 (undefined label) and all
-- other TexLab diagnostics are preserved.
function M.filter_texlab_diagnostics(diagnostics, is_uslegal)
  if not diagnostics or not is_uslegal then
    return diagnostics or {}
  end
  local filtered = {}
  for _, diagnostic in ipairs(diagnostics) do
    if not matches_citation_false_positive(diagnostic) then
      filtered[#filtered + 1] = diagnostic
    end
  end
  return filtered
end

M.is_texlab_citation_false_positive = matches_citation_false_positive

function M.severity_from_qf_type(qf_type)
  if qf_type == "E" or qf_type == "e" then
    return ERROR
  elseif qf_type == "W" or qf_type == "w" then
    return WARN
  elseif qf_type == "I" or qf_type == "i" then
    return INFO
  end
  return HINT
end

function M.severity_label(severity)
  return ({ [ERROR] = "ERROR", [WARN] = "WARN", [INFO] = "INFO", [HINT] = "HINT" })[severity] or "DIAG"
end

return M
