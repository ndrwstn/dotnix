-- users/austin/nixvim/tests/uslegal_diagnostics_test.lua
--
-- Lightweight synthetic tests for the pure USLEGAL document identification,
-- policy/classification functions, and per-main-document context logic.
-- No real/private documents, no network, no user configuration.
--
-- Run isolated (example):
--   nvim --clean --headless -u NONE -i NONE \
--     --cmd 'set packpath=' \
--     --cmd 'lua vim.o.runtimepath = vim.env.VIMRUNTIME' \
--     --cmd 'set noloadplugins' \
--     -l users/austin/nixvim/tests/uslegal_diagnostics_test.lua

local script = debug.getinfo(1, "S").source:sub(2)
local repo_nixvim = vim.fn.fnamemodify(script, ":p:h:h")
local diagnostics_dir = repo_nixvim .. "/diagnostics"

for _, name in ipairs({
  "config",
  "document",
  "policy",
  "context",
  "collect",
  "trouble",
}) do
  package.preload["uslegal." .. name] = assert(loadfile(diagnostics_dir .. "/" .. name .. ".lua"))
end

-- Synthetic stub for Trouble item conversion in the isolated test runtime.
package.preload["trouble.item"] = function()
  return {
    new = function(opts)
      return opts
    end,
  }
end

local config = require("uslegal.config")
local document = require("uslegal.document")
local policy = require("uslegal.policy")
local context = require("uslegal.context")
local collect = require("uslegal.collect")
local trouble = require("uslegal.trouble")

local passed = 0
local failed = 0

local function test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    io.stderr:write("FAIL: " .. name .. "\n" .. tostring(err) .. "\n")
  end
end

local function assert_eq(actual, expected, label)
  if actual ~= expected then
    error(("%s: expected %s, got %s"):format(tostring(label), tostring(expected), tostring(actual)))
  end
end

local function assert_true(value, label)
  if not value then
    error(tostring(label) .. ": expected truthy value")
  end
end

local function write_file(path, lines)
  local dir = vim.fn.fnamemodify(path, ":h")
  vim.fn.mkdir(dir, "p")
  assert(vim.fn.writefile(lines, path) == 0, "writefile failed: " .. path)
end

-- ---------------------------------------------------------------------------
-- Document recognition
-- ---------------------------------------------------------------------------

test("all six USLEGAL classes recognize all four stages", function()
  for class_name in pairs(config.document_classes) do
    for _, stage in ipairs(config.stages) do
      local result = document.identify({
        "\\documentclass[version=" .. stage .. "]{" .. class_name .. "}",
        "\\begin{document}",
      })
      assert_eq(result.is_uslegal, true, "class " .. class_name)
      assert_eq(result.class, class_name, "class name")
      assert_eq(result.stage, stage, "stage " .. stage)
      assert_eq(result.stage_known, true, "stage known")
    end
  end
end)

test("missing version defaults to rough", function()
  local result = document.identify("\\documentclass{uslegal_pleading}")
  assert_eq(result.is_uslegal, true, "uslegal")
  assert_eq(result.stage, "rough", "default stage")
  assert_eq(result.reason, "default_stage", "reason")
end)

test("multiline documentclass, whitespace, braced version", function()
  local result = document.identify({
    "\\documentclass",
    "  [",
    "    foo = {a, b},",
    "    version = { proof },",
    "  ]",
    "  {uslegal_letter}",
  })
  assert_eq(result.is_uslegal, true, "uslegal")
  assert_eq(result.stage, "proof", "stage")
  assert_eq(result.class, "uslegal_letter", "class")
end)

test("nested braces and brackets inside class options", function()
  local result = document.identify("\\documentclass[foo={a]b, c}, version={final}]{uslegal_appellatebrief}")
  assert_eq(result.is_uslegal, true, "uslegal")
  assert_eq(result.stage, "final", "stage")
  assert_eq(result.class, "uslegal_appellatebrief", "class")
end)

test("commented-out declarations and options are ignored", function()
  local commented = document.identify({
    "% \\documentclass[version=final]{uslegal_blank}",
    "\\documentclass[% version=final",
    "  version=review]{uslegal_letter}",
  })
  assert_eq(commented.is_uslegal, true, "uslegal")
  assert_eq(commented.stage, "review", "commented option ignored")
  assert_eq(commented.class, "uslegal_letter", "class")

  local only_comment = document.identify({
    "% \\documentclass[version=final]{uslegal_blank}",
    "This is prose mentioning uslegal and uslegal_blank.",
  })
  assert_eq(only_comment.is_uslegal, false, "commented declaration only")
end)

test("unrelated uslegal word inside ordinary article is not USLEGAL", function()
  local result = document.identify({
    "% This article mentions uslegal terminology.",
    "\\documentclass{article}",
    "\\begin{document}",
  })
  assert_eq(result.is_uslegal, false, "article")
end)

test("legacy legallatex and unknown future classes are not USLEGAL", function()
  local legacy = document.identify("\\documentclass[version=final]{legallatex-motion}")
  assert_eq(legacy.is_uslegal, false, "legacy class")
  local future = document.identify("\\documentclass[version=final]{uslegal_futurething}")
  assert_eq(future.is_uslegal, false, "future class")
end)

test("dynamic/unresolvable version retains USLEGAL with unknown stage", function()
  local dynamic = document.identify("\\documentclass[version=\\myversion]{uslegal_blank}")
  assert_eq(dynamic.is_uslegal, true, "dynamic uslegal")
  assert_eq(dynamic.stage, "unknown", "dynamic stage")
  assert_eq(dynamic.stage_known, false, "dynamic stage known")
  assert_eq(dynamic.reason, "dynamic_version", "dynamic reason")

  local empty = document.identify("\\documentclass[version={}]{uslegal_blank}")
  assert_eq(empty.is_uslegal, true, "empty version uslegal")
  assert_eq(empty.stage, "unknown", "empty version stage")
end)

-- ---------------------------------------------------------------------------
-- Policy and classification
-- ---------------------------------------------------------------------------

test("compilation and USLEGAL errors remain visible in every stage", function()
  for _, stage in ipairs(config.stages) do
    assert_eq(policy.is_visible(stage, "compilation_error"), true, "compile " .. stage)
    assert_eq(policy.is_visible(stage, "uslegal_error"), true, "uslegal " .. stage)
    assert_eq(policy.is_visible(stage, "missing_file"), true, "missing " .. stage)
    assert_eq(policy.is_visible(stage, "undefined_command"), true, "undef " .. stage)
  end
end)

test("rough defers layout; proof/final expose layout; inventory shows all", function()
  assert_eq(policy.is_visible("rough", "overfull"), false, "rough overfull")
  assert_eq(policy.is_visible("rough", "underfull"), false, "rough underfull")
  assert_eq(policy.is_visible("review", "overfull"), false, "review overfull")
  assert_eq(policy.is_visible("proof", "overfull"), true, "proof overfull")
  assert_eq(policy.is_visible("final", "overfull"), true, "final overfull")
  assert_eq(policy.is_visible("proof", "underfull"), true, "proof underfull")
  assert_eq(policy.is_visible("rough", "overfull", true), true, "inventory overfull")
  assert_eq(policy.is_visible("rough", "chktex", true), true, "inventory chktex")
end)

test("deferred findings remain accessible and unknown findings remain visible", function()
  assert_eq(policy.is_visible("rough", "style"), false, "rough style")
  assert_eq(policy.is_visible("rough", "agent_citations"), false, "rough agent")
  assert_eq(policy.is_visible("review", "agent_citations"), true, "review agent")
  assert_eq(policy.is_visible("proof", "agent_citations"), false, "proof agent")
  assert_eq(policy.is_visible("final", "agent_citations"), true, "final agent")
  for _, stage in ipairs(config.stages) do
    assert_eq(policy.is_visible(stage, "unknown"), true, "unknown " .. stage)
    assert_eq(policy.is_visible(stage, "unclassified_xyz"), true, "unclassified " .. stage)
  end
end)

test("unknown stage falls back comprehensively", function()
  assert_eq(policy.is_visible("unknown", "overfull"), true, "unknown overfull")
  assert_eq(policy.is_visible("unknown", "style"), true, "unknown style")
  assert_eq(policy.is_visible(nil, "chktex"), true, "nil stage chktex")
  assert_eq(policy.priority("unknown", "overfull"), "ATTENTION", "conservative priority")
  assert_eq(policy.priority("unknown", "compilation_error"), "CRITICAL", "critical priority")
end)

test("classifier maps compiler output categories", function()
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Overfull \\hbox (1pt too wide) at lines 1--2",
    }),
    "overfull",
    "overfull"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Underfull \\hbox (badness 10000) at lines 1--2",
    }),
    "underfull",
    "underfull"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Missing character: There is no x in font Foo!",
    }),
    "font_glyph",
    "font glyph"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "E",
      severity = 1,
      message = "Undefined control sequence.",
    }),
    "undefined_command",
    "undefined command"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "E",
      severity = 1,
      message = "LaTeX Error: File `missing.sty' not found.",
    }),
    "missing_file",
    "missing file"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "E",
      severity = 1,
      message = "USLEGAL error: unfinished placeholder",
    }),
    "uslegal_error",
    "uslegal error wins over deferred placeholder keyword"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Unfinished placeholder TODO remains",
    }),
    "unfinished_placeholders",
    "placeholder warning"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Agent-marked citation detected",
    }),
    "agent_citations",
    "agent citation"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Reference `case' undefined",
    }),
    "unresolved_references",
    "unresolved reference"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Exhibit A not found",
    }),
    "missing_exhibits",
    "missing exhibit"
  )
end)

test("classifier maps producer-specific sources and codes", function()
  assert_eq(
    policy.classify({
      source = "texlab",
      code = 10,
      message = "Undefined label",
      severity = 2,
    }),
    "unresolved_references",
    "texlab code 10"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      code = "MORFOLOGIK_RULE_EN_US",
      message = "Possible spelling mistake",
      severity = 2,
    }),
    "spelling",
    "ltex spelling"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      code = "EN_QUOTES",
      message = "Use quotation marks",
      severity = 2,
    }),
    "punctuation",
    "ltex punctuation"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      code = "STYLE_RULE",
      message = "Style suggestion",
      severity = 2,
    }),
    "style",
    "ltex style"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      code = "SOMETHING_ELSE",
      message = "Review this",
      severity = 2,
    }),
    "grammar",
    "ltex default ordinary prose feedback"
  )
  assert_eq(
    policy.classify({ source = "typos", message = "`teh` should be `the`", severity = 2 }),
    "mechanical_typos",
    "typos"
  )
  assert_eq(policy.classify({ source = "chktex", code = "1", message = "Sentence", severity = 2 }), "chktex", "chktex")
end)

test("TexLab citation filter is narrow and USLEGAL-only", function()
  local citation_fp = { code = 11, message = "Undefined reference" }
  local undefined_label = { code = 10, message = "Undefined reference" }
  local other_code = { code = 11, message = "Undefined label" }
  local other_message = { code = 12, message = "Undefined reference" }

  local all = { citation_fp, undefined_label, other_code, other_message }

  local ordinary = policy.filter_texlab_diagnostics(all, false)
  assert_eq(#ordinary, 4, "ordinary documents untouched")

  local uslegal = policy.filter_texlab_diagnostics(all, true)
  assert_eq(#uslegal, 3, "only exact citation false positive removed")
  assert_eq(uslegal[1], undefined_label, "code 10 preserved")
  assert_eq(uslegal[2], other_code, "other code preserved")
  assert_eq(uslegal[3], other_message, "other message preserved")
end)

-- ---------------------------------------------------------------------------
-- Section layout, citation detection, spelling/writing/technical mapping
-- ---------------------------------------------------------------------------

local function read_repo_file(path)
  local f = assert(io.open(path, "r"), "cannot read " .. path)
  local content = f:read("*a")
  f:close()
  return content
end

local function balanced_block(text, open_index)
  local depth = 0
  local in_string = false
  local i = open_index
  while i <= #text do
    local ch = text:sub(i, i)
    if in_string then
      if ch == "\\" then
        i = i + 1
      elseif ch == '"' then
        in_string = false
      end
    elseif ch == '"' then
      in_string = true
    elseif ch == "{" then
      depth = depth + 1
    elseif ch == "}" then
      depth = depth - 1
      if depth == 0 then
        return text:sub(open_index, i)
      end
    end
    i = i + 1
  end
  error("unbalanced Nix block")
end

local function extract_trouble_mode(content, name)
  local needle = name .. " = {"
  local start = content:find(needle, 1, true)
  assert(start, "Trouble mode not found: " .. name)
  local open_index = start + #needle - 1
  local block = balanced_block(content, open_index)
  local titles = {}
  for title in block:gmatch('title%s*=%s*"([^"]+)"') do
    titles[#titles + 1] = title
  end
  local sources = {}
  for source in block:gmatch('source%s*=%s*"([^"]+)"') do
    sources[#sources + 1] = source
  end
  return titles, sources
end

test("five sections exist in exact order in both Trouble modes and sources", function()
  assert_eq(
    table.concat(config.section_order, ","),
    "compilation,citation,spelling,writing,technical",
    "central section order"
  )

  local names = { "COMPILATION", "CITATION", "SPELLING", "WRITING", "TECHNICAL" }
  local sections = { "compilation", "citation", "spelling", "writing", "technical" }
  local nix = read_repo_file(repo_nixvim .. "/plugins.nix")

  for _, mode in ipairs({
    { name = "uslegal", prefix = "uslegal." },
    { name = "uslegal_all", prefix = "uslegal.all_" },
  }) do
    local titles, sources = extract_trouble_mode(nix, mode.name)
    assert_eq(#titles, 5, mode.name .. " title count")
    assert_eq(#sources, 5, mode.name .. " source count")
    for i, section in ipairs(sections) do
      assert_eq(sources[i], mode.prefix .. section, mode.name .. " source " .. section)
      assert_true(titles[i]:find(names[i], 1, true) ~= nil, mode.name .. " title " .. names[i])
    end
  end

  local get = trouble._internal.source_get_table()
  local keys = vim.tbl_keys(get)
  table.sort(keys)
  local expected = {
    "all_citation",
    "all_compilation",
    "all_spelling",
    "all_technical",
    "all_writing",
    "citation",
    "compilation",
    "spelling",
    "technical",
    "writing",
  }
  assert_eq(table.concat(keys, ","), table.concat(expected, ","), "registered source names")
end)

test("empty sections produce no items and split cleanly", function()
  local sections = collect.split_by_section({})
  local keys = vim.tbl_keys(sections)
  table.sort(keys)
  local expected_keys = vim.deepcopy(config.section_order)
  table.sort(expected_keys)
  assert_eq(table.concat(keys, ","), table.concat(expected_keys, ","), "all section keys")
  for _, name in ipairs(config.section_order) do
    assert_eq(#sections[name], 0, "empty " .. name)
  end
  assert_eq(#collect.to_trouble_items({}), 0, "no items for empty sections")
end)

test("confirmed USLEGAL and conventional citation messages classify into CITATION", function()
  local cases = {
    { "No citation 'case1' found on input line 12.", "missing_citation", 1 },
    { "No citation index form found for 'case1' on input line 12.", "citation_form_error", 2 },
    { "For 'case1', no 'short' written citation form found on input line 12.", "citation_form_error", 2 },
    { "For 'case1' no citation option 'pincite' found on input line 12.", "citation_form_error", 2 },
    { "Failed to generate citation key, case1 citation ignored.", "citation_form_error", 2 },
    { "For 'case1', citation_select failed!", "citation_form_error", 2 },
    { "Citations require pincite on input line 12.", "citation_form_error", 2 },
    {
      "Citation 'case1' is marked agent=draft. Review and clear the agent flag before finalizing on input line 12.",
      "agent_citations",
      4,
    },
    { "Citation 'case1' uses unsupported agent value 'draft'.", "citation_verification", 4 },
    { "Citation 'case1' undefined", "missing_citation", 1 },
    { "Undefined citation", "missing_citation", 1 },
    { "There were undefined citations.", "missing_citation", 1 },
    { "Package uslegal_citation Warning: No citation 'case1' found on input line 9.", "missing_citation", 1 },
    {
      "PACKAGE USLEGAL_CITATION WARNING: FAILED TO GENERATE CITATION KEY,\n  CASE1 CITATION IGNORED.",
      "citation_form_error",
      2,
    },
  }
  for _, case in ipairs(cases) do
    local message, expected_category, expected_rank = case[1], case[2], case[3]
    local category = policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = message,
    })
    assert_eq(category, expected_category, "category for: " .. message)
    assert_eq(policy.section_for(category, "vimtex"), "citation", "section for: " .. message)
    assert_eq(policy.citation_rank(category), expected_rank, "citation rank for: " .. message)
  end
end)

test("missing and broken citations visible all stages; agent citations keep stage policy", function()
  for _, stage in ipairs(config.stages) do
    for _, category in ipairs({
      "missing_citation",
      "citation_form_error",
      "citation_error",
      "citation_verification",
    }) do
      assert_eq(policy.is_visible(stage, category), true, category .. " visible in " .. stage)
    end
  end
  assert_eq(policy.is_visible("rough", "agent_citations"), false, "agent rough deferred")
  assert_eq(policy.is_visible("review", "agent_citations"), true, "agent review visible")
  assert_eq(policy.is_visible("proof", "agent_citations"), false, "agent proof deferred")
  assert_eq(policy.is_visible("final", "agent_citations"), true, "agent final visible")
  assert_eq(policy.priority("rough", "missing_citation"), "CRITICAL", "missing citation prominent")
end)

test("actual compiler errors stay visible and never become deferred categories", function()
  for _, stage in ipairs(config.stages) do
    assert_eq(policy.is_visible(stage, "compilation_error"), true, "compilation error " .. stage)
  end
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "E",
      severity = 1,
      message = "Unfinished placeholder caused an error",
    }),
    "compilation_error",
    "error mentioning placeholder"
  )
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "E",
      severity = 1,
      message = "Citation 'case1' is marked agent=draft.",
    }),
    "citation_error",
    "error with agent-marked citation stays visible"
  )
  local category = policy.classify({
    producer = "vimtex",
    qf_type = "E",
    severity = 1,
    message = "Citation 'case1' is marked agent=draft.",
  })
  assert_eq(policy.section_for(category, "vimtex"), "citation", "error remains citation section")
  for _, stage in ipairs(config.stages) do
    assert_eq(policy.is_visible(stage, category), true, "citation error visible " .. stage)
  end
end)

test("ordinary undefined labels and references are not citation failures", function()
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "Reference `sec:facts' undefined on input line 4.",
    }),
    "unresolved_references",
    "compiler undefined reference"
  )
  assert_eq(policy.section_for("unresolved_references", "vimtex"), "compilation", "compiler cross-reference")
  assert_eq(
    policy.classify({
      source = "texlab",
      code = 10,
      message = "Undefined label",
      severity = 2,
    }),
    "unresolved_references",
    "texlab undefined label"
  )
  assert_eq(policy.section_for("unresolved_references", "texlab"), "technical", "texlab structural")
  assert_eq(
    policy.classify({
      producer = "vimtex",
      qf_type = "W",
      severity = 2,
      message = "There were undefined references.",
    }),
    "unresolved_references",
    "generic undefined references"
  )
end)

test("spelling, writing, and technical producers map to correct sections", function()
  -- Typos adapter uses source labels beginning with "[typos]".
  local typos_category = policy.classify({
    source = "[typos] typo",
    message = "`teh` should be `the`",
    severity = 2,
  })
  assert_eq(typos_category, "mechanical_typos", "typos category")
  assert_eq(policy.section_for(typos_category, "typos"), "spelling", "typos section")

  -- LTeX spelling rule identifiers, including structured codes and locale variants.
  for _, code in ipairs({
    "MORFOLOGIK_RULE_EN_US",
    "MORFOLOGIK_RULE_EN_GB",
    { value = "MORFOLOGIK_RULE_EN_US" },
  }) do
    local cat = policy.classify({
      source = "LTeX",
      code = code,
      message = "Possible spelling mistake found",
      severity = 2,
    })
    assert_eq(cat, "spelling", "ltex spelling rule")
    assert_eq(policy.section_for(cat, "ltex"), "spelling", "ltex spelling section")
  end
  assert_eq(
    policy.classify({
      source = "LanguageTool",
      code = "MORFOLOGIK_RULE_EN_US",
      message = "Possible spelling mistake found",
      severity = 2,
    }),
    "spelling",
    "LanguageTool spelling source"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      message = "Possible spelling mistake found",
      severity = 2,
    }),
    "spelling",
    "LTeX spelling wording fallback without rule code"
  )
  assert_eq(
    policy.classify({
      source = "LTeX",
      code = "UNKNOWN_RULE",
      message = "Possible spelling mistake found",
      severity = 2,
    }),
    "grammar",
    "ambiguous coded LTeX finding stays ordinary prose feedback"
  )

  local grammar = policy.classify({
    source = "LTeX",
    code = "GRAMMAR_RULE",
    message = "This sentence has a grammar problem.",
    severity = 2,
  })
  assert_eq(grammar, "grammar", "ltex grammar")
  assert_eq(policy.section_for(grammar, "ltex"), "writing", "ltex writing section")

  -- A LanguageTool grammar message mentioning "citation" stays WRITING.
  local citation_word_grammar = policy.classify({
    source = "LTeX",
    code = "GRAMMAR_RULE",
    message = "A citation to the record should be revised.",
    severity = 2,
  })
  assert_eq(citation_word_grammar, "grammar", "ltex citation-word grammar")
  assert_eq(policy.section_for(citation_word_grammar, "ltex"), "writing", "citation-word message remains writing")

  -- ChkTeX spacing recommendation mentioning a citation command stays TECHNICAL.
  local chktex = policy.classify({
    source = "chktex",
    code = "1",
    message = "Delete this space before citation command",
    severity = 2,
  })
  assert_eq(chktex, "chktex", "chktex category")
  assert_eq(policy.section_for(chktex, "chktex"), "technical", "chktex technical")

  -- Generic and label TexLab diagnostics remain TECHNICAL.
  for _, case in ipairs({
    { code = 99, message = "Unused label" },
    { code = 10, message = "Undefined label" },
  }) do
    local cat = policy.classify({
      source = "texlab",
      code = case.code,
      message = case.message,
      severity = 2,
    })
    assert_eq(policy.section_for(cat, "texlab"), "technical", "texlab structural technical")
  end

  -- A genuinely citation-specific language-server message maps to CITATION.
  local texlab_citation = policy.classify({
    source = "texlab",
    code = 11,
    message = "Undefined citation 'case1'",
    severity = 2,
  })
  assert_eq(texlab_citation, "missing_citation", "texlab citation category")
  assert_eq(policy.section_for(texlab_citation, "texlab"), "citation", "texlab citation section")
end)

test("section fallback keeps unknown records visible and in a single section", function()
  assert_eq(policy.section_for("brand_new_unmapped_category", "vimtex"), "technical", "unknown category fallback")
  assert_eq(policy.section_for(nil, nil), "technical", "nil category fallback")
  assert_eq(policy.is_visible("rough", "brand_new_unmapped_category"), true, "unknown category visible")
  local sections = collect.split_by_section({
    { section = "unrecognized_section", category = "x", message = "keep me" },
  })
  assert_eq(#sections.technical, 1, "record retained in technical fallback")
  assert_eq(sections.technical[1].message, "keep me", "message preserved")
  for _, name in ipairs(config.section_order) do
    if name ~= "technical" then
      assert_eq(#sections[name], 0, "fallback not duplicated in " .. name)
    end
  end
end)

test("automatic opening eligibility follows origin, not section", function()
  assert_eq(
    policy.should_auto_open({ { origin = "compiler", section = "citation" } }),
    true,
    "citation compiler origin"
  )
  assert_eq(policy.should_auto_open({ { origin = "compiler", section = "compilation" } }), true, "compilation origin")
  assert_eq(policy.should_auto_open({ { origin = "diagnostic", section = "citation" } }), false, "diagnostic citation")
  assert_eq(policy.should_auto_open({ { origin = "diagnostic", section = "spelling" } }), false, "spelling diagnostic")
  assert_eq(policy.should_auto_open({}), false, "empty records")
end)

-- ---------------------------------------------------------------------------
-- Context, inheritance, transitions, and duplicate handling
-- ---------------------------------------------------------------------------

local tmpdir = vim.fn.tempname()
vim.fn.mkdir(tmpdir, "p")

local function open_buffer(path)
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "tex"
  return buf
end

local function set_vimtex(buf, main_rel, sources)
  local main = tmpdir .. "/" .. main_rel
  vim.b[buf].vimtex = {
    tex = main,
    root = tmpdir,
    main_parser = "current file verified",
    sources = sources,
  }
end

local main_path = tmpdir .. "/motion.tex"
local other_path = tmpdir .. "/other.tex"
local article_path = tmpdir .. "/article.tex"
local included_path = tmpdir .. "/sections/facts.tex"

write_file(main_path, {
  "\\documentclass[version=review]{uslegal_motionpackage}",
  "\\begin{document}",
  "\\input{sections/facts}",
  "\\end{document}",
})
write_file(included_path, { "Included text without a documentclass." })
write_file(other_path, {
  "\\documentclass[version=rough]{uslegal_pleading}",
  "\\begin{document}",
})
write_file(article_path, {
  "\\documentclass[version=final]{article}",
  "\\begin{document}",
})

local main_buf, included_buf, other_buf, article_buf

test("included file inherits main document stage", function()
  main_buf = open_buffer(main_path)
  set_vimtex(main_buf, "motion.tex", { "motion.tex", "sections/facts.tex" })
  local ctx = context.context_for_buf(main_buf)
  assert_true(ctx ~= nil, "main context")
  assert_eq(ctx.stage, "review", "main stage")

  included_buf = open_buffer(included_path)
  set_vimtex(included_buf, "motion.tex", { "motion.tex", "sections/facts.tex" })
  local ictx = context.context_for_buf(included_buf)
  assert_true(ictx ~= nil, "included context")
  assert_eq(ictx.main_path, ctx.main_path, "included main path")
  assert_eq(ictx.stage, "review", "included stage")
  assert_true(ictx.files[included_path] == true, "included in project files")

  local by_path = context.context_for_path(included_path)
  assert_true(by_path ~= nil and by_path.main_path == ctx.main_path, "path resolution")
end)

test("two simultaneous documents keep distinct stages", function()
  other_buf = open_buffer(other_path)
  set_vimtex(other_buf, "other.tex", { "other.tex" })
  local octx = context.context_for_buf(other_buf)
  assert_true(octx ~= nil, "other context")
  assert_eq(octx.stage, "rough", "other stage")
  local mctx = context.context_for_buf(main_buf)
  assert_eq(mctx.stage, "review", "main stage still review")
  assert_true(octx.main_path ~= mctx.main_path, "distinct main docs")
end)

test("transition from rough to review updates cached stage", function()
  local before = context.context_for_buf(other_buf)
  assert_eq(before.stage, "rough", "before")
  vim.api.nvim_buf_set_lines(other_buf, 0, 1, false, {
    "\\documentclass[version=review]{uslegal_pleading}",
  })
  local after = context.context_for_buf(other_buf)
  assert_eq(after.stage, "review", "after")
end)

test("ordinary LaTeX and legacy classes remain ordinary", function()
  article_buf = open_buffer(article_path)
  set_vimtex(article_buf, "article.tex", { "article.tex" })
  assert_eq(context.context_for_buf(article_buf), nil, "article nil")
end)

test("unknown-stage context remains USLEGAL and comprehensive", function()
  local dynamic_path = tmpdir .. "/dynamic.tex"
  write_file(dynamic_path, {
    "\\documentclass[version=\\docversion]{uslegal_blank}",
    "\\begin{document}",
  })
  local buf = open_buffer(dynamic_path)
  set_vimtex(buf, "dynamic.tex", { "dynamic.tex" })
  local ctx = context.context_for_buf(buf)
  assert_true(ctx ~= nil, "dynamic context")
  assert_eq(ctx.stage, "unknown", "dynamic stage")
  assert_eq(ctx.stage_known, false, "dynamic stage known")
  assert_eq(policy.is_visible(ctx.stage, "overfull"), true, "fallback visible")
end)

test("stage-visible collection and inventory differ; dedupe keeps inventory overlap", function()
  local ctx = context.context_for_buf(main_buf)
  assert_true(ctx ~= nil, "main context")
  assert_eq(ctx.stage, "review", "main review stage")

  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 2,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Overfull \\hbox (2pt too wide) at lines 2--3",
      },
      {
        valid = 1,
        type = "W",
        lnum = 3,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Undefined label",
      },
    },
  })

  local ns = vim.api.nvim_create_namespace("uslegal-test-texlab")
  vim.diagnostic.set(ns, main_buf, {
    {
      lnum = 2,
      col = 0,
      end_lnum = 2,
      end_col = 1,
      severity = vim.diagnostic.severity.WARN,
      source = "texlab",
      code = 10,
      message = "Undefined label",
    },
  })

  local visible = collect.gather(ctx, { inventory = false })
  local visible_categories = {}
  for _, record in ipairs(visible) do
    visible_categories[record.category] = (visible_categories[record.category] or 0) + 1
  end
  assert_eq(visible_categories.overfull, nil, "review defers overfull")
  assert_eq(visible_categories.unresolved_references, 1, "texlab duplicate removed")
  vim.diagnostic.reset(ns, main_buf)
end)

test("TexLab duplicate of VimTeX finding is removed only in ordinary view", function()
  local ctx = context.context_for_buf(main_buf)
  local diag_ns = vim.api.nvim_create_namespace("uslegal-test-dedupe")
  vim.diagnostic.reset(diag_ns, main_buf)

  -- Use a unique line/message to avoid interference from earlier tests.
  local unique_message = "Unique undefined label ZZZ"
  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 3,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = unique_message,
      },
    },
  })
  vim.diagnostic.set(diag_ns, main_buf, {
    {
      lnum = 2,
      col = 0,
      end_lnum = 2,
      end_col = 1,
      severity = vim.diagnostic.severity.WARN,
      source = "texlab",
      code = 10,
      message = unique_message,
    },
  })
  local visible = collect.gather(ctx, { inventory = false })
  local count = 0
  for _, record in ipairs(visible) do
    if record.filename == main_path and record.message == unique_message then
      count = count + 1
    end
  end
  assert_eq(count, 1, "duplicate removed in ordinary view")

  local all = collect.gather(ctx, { inventory = true })
  local inventory_count = 0
  for _, record in ipairs(all) do
    if record.filename == main_path and record.message == unique_message then
      inventory_count = inventory_count + 1
    end
  end
  assert_eq(inventory_count, 2, "inventory preserves producer overlap")
  vim.diagnostic.reset(diag_ns, main_buf)
end)

test("collected records use all five sections exactly once and preserve metadata", function()
  local ctx = context.context_for_buf(main_buf)
  assert_true(ctx ~= nil, "main context")
  assert_eq(ctx.stage, "review", "main review stage")

  local ns = vim.api.nvim_create_namespace("uslegal-test-sections")
  vim.diagnostic.reset(ns, main_buf)

  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 3,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "No citation 'case9' found on input line 3.",
      },
      {
        valid = 1,
        type = "W",
        lnum = 4,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Unfinished placeholder TODO remains",
      },
      {
        valid = 1,
        type = "E",
        lnum = 5,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Undefined control sequence.",
      },
      {
        valid = 1,
        type = "W",
        lnum = 2,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Overfull \\hbox (2pt too wide) at lines 2--3",
      },
    },
  })

  vim.diagnostic.set(ns, main_buf, {
    {
      lnum = 1,
      col = 0,
      end_lnum = 1,
      end_col = 3,
      severity = vim.diagnostic.severity.WARN,
      source = "[typos] typo",
      message = "`teh` should be `the`",
    },
    {
      lnum = 1,
      col = 4,
      end_lnum = 1,
      end_col = 8,
      severity = vim.diagnostic.severity.WARN,
      source = "LTeX",
      code = "MORFOLOGIK_RULE_EN_US",
      message = "Possible spelling mistake found",
    },
    {
      lnum = 2,
      col = 0,
      end_lnum = 2,
      end_col = 5,
      severity = vim.diagnostic.severity.WARN,
      source = "LTeX",
      code = "GRAMMAR_RULE",
      message = "A citation to the record should be revised.",
    },
    {
      lnum = 3,
      col = 0,
      end_lnum = 3,
      end_col = 3,
      severity = vim.diagnostic.severity.INFO,
      source = "chktex",
      code = "1",
      message = "Delete this space before citation command",
    },
    {
      lnum = 4,
      col = 0,
      end_lnum = 4,
      end_col = 3,
      severity = vim.diagnostic.severity.WARN,
      source = "texlab",
      code = 99,
      message = "Unused label",
    },
  })

  local ordinary = collect.gather(ctx, { inventory = false })
  assert_eq(#ordinary, 8, "ordinary count")
  local sections = collect.split_by_section(ordinary)
  assert_eq(#sections.compilation, 2, "compilation count")
  assert_eq(#sections.citation, 1, "citation count")
  assert_eq(#sections.spelling, 2, "spelling count")
  assert_eq(#sections.writing, 1, "writing count")
  assert_eq(#sections.technical, 2, "technical count")
  assert_true(policy.should_auto_open(ordinary), "compiler citation/placeholder qualifies")

  local all = collect.gather(ctx, { inventory = true })
  assert_eq(#all, 9, "inventory includes deferred overfull")
  local all_sections = collect.split_by_section(all)
  assert_eq(#all_sections.compilation, 3, "inventory compilation count")

  local seen = {}
  local total_split = 0
  for _, section_name in ipairs(config.section_order) do
    for _, record in ipairs(all_sections[section_name]) do
      assert_eq(seen[record], nil, "record appears in exactly one section")
      seen[record] = section_name
      assert_eq(record.section, section_name, "record section matches split")
      total_split = total_split + 1
    end
  end
  assert_eq(total_split, #all, "all records split once")

  local missing_citation = nil
  local typos_spelling = nil
  local ltex_spelling = nil
  for _, record in ipairs(all) do
    if record.category == "missing_citation" then
      missing_citation = record
    elseif record.category == "mechanical_typos" then
      typos_spelling = record
    elseif record.category == "spelling" then
      ltex_spelling = record
    end
  end
  assert_true(missing_citation ~= nil, "missing citation record")
  assert_eq(missing_citation.section, "citation", "missing citation section")
  assert_eq(missing_citation.origin, "compiler", "missing citation origin")
  assert_eq(missing_citation.citation_rank, 1, "missing citation rank")
  assert_eq(missing_citation.severity, 2, "missing citation original WARN severity preserved")
  assert_eq(missing_citation.lnum, 3, "missing citation line")
  assert_eq(missing_citation.col, 0, "missing citation column")
  assert_eq(missing_citation.filename, main_path, "missing citation filename")
  assert_eq(missing_citation.message, "No citation 'case9' found on input line 3.", "message preserved")
  assert_true(missing_citation.raw and missing_citation.raw.qf_item ~= nil, "raw qf metadata preserved")

  assert_true(typos_spelling ~= nil, "typos spelling record")
  assert_eq(typos_spelling.section, "spelling", "typos section")
  assert_eq(typos_spelling.origin, "diagnostic", "typos origin")
  assert_eq(typos_spelling.source_label, "[typos] typo", "full typos source label preserved")
  assert_eq(typos_spelling.severity, vim.diagnostic.severity.WARN, "typos severity preserved")
  assert_true(ltex_spelling ~= nil and ltex_spelling.origin == "diagnostic", "ltex spelling record")

  -- Display item conversion carries section/citation ordering and keeps origin.
  local items = collect.to_trouble_items(all)
  assert_eq(#items, #all, "item conversion count")
  local found_citation_item = false
  for _, item in ipairs(items) do
    if item.category == "missing_citation" then
      found_citation_item = true
      assert_eq(item.section, "citation", "item section")
      assert_eq(item.citation_rank, 1, "item citation rank")
      assert_eq(item.origin, "compiler", "item origin")
      assert_eq(item.producer, "VimTeX", "item source label")
      assert_eq(item.severity, 2, "item original severity")
    end
  end
  assert_true(found_citation_item, "citation item present")

  -- Spelling-only editor diagnostics never qualify automatic compile opening.
  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {},
  })
  local spelling_only = collect.gather(ctx, { inventory = false })
  assert_eq(#spelling_only, 5, "spelling/prose/editor-only count")
  assert_eq(policy.should_auto_open(spelling_only), false, "spelling-only no auto-open")
  for _, record in ipairs(spelling_only) do
    assert_eq(record.origin, "diagnostic", "editor diagnostic origin")
  end

  vim.diagnostic.reset(ns, main_buf)
  context.set_compile_snapshot(ctx.main_path, { status = "success", root = tmpdir, items = {} })
end)

test("citation-only compiler result auto-opens; deferred rough layout does not", function()
  local ctx = context.context_for_buf(main_buf)
  assert_eq(ctx.stage, "review", "main review stage")

  -- Citation-only compiler result (missing citation warning) qualifies.
  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 3,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "No citation 'case9' found on input line 3.",
      },
    },
  })
  local citation_only = collect.gather(ctx, { inventory = false })
  assert_eq(#citation_only, 1, "citation-only record count")
  assert_eq(citation_only[1].section, "citation", "citation section")
  assert_true(policy.should_auto_open(citation_only), "citation-only compiler result opens Trouble")

  -- Agent-marked citation warning in review qualifies.
  context.set_compile_snapshot(ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 3,
        col = 1,
        bufnr = main_buf,
        filename = main_path,
        text = "Citation 'case9' is marked agent=draft. Review and clear the agent flag before finalizing on input line 3.",
      },
    },
  })
  local agent_only = collect.gather(ctx, { inventory = false })
  assert_eq(#agent_only, 1, "agent record count")
  assert_eq(agent_only[1].category, "agent_citations", "agent category")
  assert_true(policy.should_auto_open(agent_only), "agent-marked compiler warning opens Trouble")

  -- Missing citation remains visible in every document stage.
  for _, stage in ipairs(config.stages) do
    local fake_ctx = {
      is_uslegal = true,
      main_path = ctx.main_path,
      stage = stage,
      files = ctx.files,
      source_order = ctx.source_order,
    }
    context.set_compile_snapshot(ctx.main_path, {
      status = "success",
      root = tmpdir,
      items = {
        {
          valid = 1,
          type = "W",
          lnum = 3,
          col = 1,
          bufnr = main_buf,
          filename = main_path,
          text = "No citation 'case9' found on input line 3.",
        },
      },
    })
    local records = collect.gather(fake_ctx, { inventory = false })
    local found = false
    for _, record in ipairs(records) do
      if record.category == "missing_citation" and record.section == "citation" then
        found = true
      end
    end
    assert_true(found, "missing citation visible in " .. stage)
  end

  -- Rough layout-only compiler result does not auto-open ordinary view.
  local rough_path = tmpdir .. "/rough.tex"
  write_file(rough_path, {
    "\\documentclass[version=rough]{uslegal_pleading}",
    "\\begin{document}",
  })
  local rough_buf = open_buffer(rough_path)
  set_vimtex(rough_buf, "rough.tex", { "rough.tex" })
  local rough_ctx = context.context_for_buf(rough_buf)
  assert_true(rough_ctx ~= nil, "rough context")
  context.set_compile_snapshot(rough_ctx.main_path, {
    status = "success",
    root = tmpdir,
    items = {
      {
        valid = 1,
        type = "W",
        lnum = 2,
        col = 1,
        bufnr = rough_buf,
        filename = rough_path,
        text = "Overfull \\hbox (2pt too wide) at lines 2--3",
      },
    },
  })
  local rough_visible = collect.gather(rough_ctx, { inventory = false })
  assert_eq(#rough_visible, 0, "rough defers layout-only")
  assert_eq(policy.should_auto_open(rough_visible), false, "deferred layout no auto-open")
  local rough_inventory = collect.gather(rough_ctx, { inventory = true })
  assert_eq(#rough_inventory, 1, "inventory shows deferred layout")
  assert_eq(rough_inventory[1].origin, "compiler", "layout compiler origin")
  assert_eq(rough_inventory[1].section, "compilation", "layout compilation section")

  -- Non-USLEGAL context remains unaffected.
  assert_eq(#collect.gather({ is_uslegal = false }, {}), 0, "non-USLEGAL gather empty")

  context.set_compile_snapshot(ctx.main_path, { status = "success", root = tmpdir, items = {} })
end)

vim.fn.delete(tmpdir, "rf")

io.stdout:write(("USLEGAL diagnostics tests: %d passed, %d failed\n"):format(passed, failed))
io.stdout:flush()
os.exit(failed == 0 and 0 or 1)
