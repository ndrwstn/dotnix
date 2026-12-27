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
}) do
  package.preload["uslegal." .. name] = assert(loadfile(diagnostics_dir .. "/" .. name .. ".lua"))
end

local config = require("uslegal.config")
local document = require("uslegal.document")
local policy = require("uslegal.policy")
local context = require("uslegal.context")
local collect = require("uslegal.collect")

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

vim.fn.delete(tmpdir, "rf")

io.stdout:write(("USLEGAL diagnostics tests: %d passed, %d failed\n"):format(passed, failed))
io.stdout:flush()
os.exit(failed == 0 and 0 or 1)
