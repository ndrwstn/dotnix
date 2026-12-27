-- users/austin/nixvim/diagnostics/config.lua
--
-- Central user-tunable configuration for stage-aware USLEGAL diagnostics.
-- This is the single obvious place to change:
--   * which document classes are recognized as USLEGAL,
--   * which findings are shown during each writing stage,
--   * how compiler/rule output is mapped into presentation categories.
--
-- Nothing in this file executes TeX, reads private documents, or sends
-- content anywhere. Parsing helpers live in document.lua and policy.lua.

local M = {}

-- Authoritative list of supported USLEGAL document classes. Add future
-- classes here deliberately. Legacy legallatex-* classes are intentionally
-- NOT included: their compatibility/semantics are unverified.
M.document_classes = {
  uslegal_motionpackage = true,
  uslegal_pleading = true,
  uslegal_appellatebrief = true,
  uslegal_discovery = true,
  uslegal_letter = true,
  uslegal_blank = true,
}

M.stages = { "rough", "review", "proof", "final" }
M.default_stage = "rough"

-- Presentation priorities. These are editorial UI priorities only; the
-- original compiler/LSP diagnostic severity is never rewritten.
M.priorities = { "CRITICAL", "ATTENTION", "ADVISORY", "DEFERRED" }
M.priority_rank = {
  CRITICAL = 1,
  ATTENTION = 2,
  ADVISORY = 3,
  DEFERRED = 4,
}

-- Stage-aware presentation policy. Change values here to tune what is
-- prominent, ordinary, advisory, or deferred at each document version.
-- DEFERRED items are omitted from the ordinary Trouble pane but remain
-- available in the comprehensive inventory (<leader>xa).
--
-- Extra categories (compiler_warning, compiler_info, texlab_structural,
-- unknown) are deliberately visible so unclassified findings are never
-- silently hidden in the first implementation.
M.policy = {
  rough = {
    compilation_error = "CRITICAL",
    missing_file = "CRITICAL",
    undefined_command = "CRITICAL",
    uslegal_error = "CRITICAL",
    unfinished_placeholders = "DEFERRED",
    agent_citations = "DEFERRED",
    unresolved_references = "ATTENTION",
    missing_exhibits = "ATTENTION",
    mechanical_typos = "ADVISORY",
    spelling = "ADVISORY",
    grammar = "ADVISORY",
    punctuation = "DEFERRED",
    style = "DEFERRED",
    chktex = "DEFERRED",
    overfull = "DEFERRED",
    underfull = "DEFERRED",
    font_glyph = "ATTENTION",
    compiler_warning = "ATTENTION",
    compiler_info = "ADVISORY",
    texlab_structural = "ATTENTION",
    unknown = "ATTENTION",
  },
  review = {
    compilation_error = "CRITICAL",
    missing_file = "CRITICAL",
    undefined_command = "CRITICAL",
    uslegal_error = "CRITICAL",
    unfinished_placeholders = "ATTENTION",
    agent_citations = "ATTENTION",
    unresolved_references = "ATTENTION",
    missing_exhibits = "ATTENTION",
    mechanical_typos = "ATTENTION",
    spelling = "ATTENTION",
    grammar = "ATTENTION",
    punctuation = "ADVISORY",
    style = "ADVISORY",
    chktex = "ADVISORY",
    overfull = "DEFERRED",
    underfull = "DEFERRED",
    font_glyph = "ATTENTION",
    compiler_warning = "ATTENTION",
    compiler_info = "ADVISORY",
    texlab_structural = "ATTENTION",
    unknown = "ATTENTION",
  },
  proof = {
    compilation_error = "CRITICAL",
    missing_file = "CRITICAL",
    undefined_command = "CRITICAL",
    uslegal_error = "CRITICAL",
    unfinished_placeholders = "ATTENTION",
    agent_citations = "DEFERRED",
    unresolved_references = "ATTENTION",
    missing_exhibits = "ATTENTION",
    mechanical_typos = "ATTENTION",
    spelling = "ATTENTION",
    grammar = "ATTENTION",
    punctuation = "ATTENTION",
    style = "ADVISORY",
    chktex = "ATTENTION",
    overfull = "ATTENTION",
    underfull = "ADVISORY",
    font_glyph = "ATTENTION",
    compiler_warning = "ATTENTION",
    compiler_info = "ADVISORY",
    texlab_structural = "ATTENTION",
    unknown = "ATTENTION",
  },
  final = {
    compilation_error = "CRITICAL",
    missing_file = "CRITICAL",
    undefined_command = "CRITICAL",
    uslegal_error = "CRITICAL",
    unfinished_placeholders = "CRITICAL",
    agent_citations = "CRITICAL",
    unresolved_references = "CRITICAL",
    missing_exhibits = "CRITICAL",
    mechanical_typos = "ATTENTION",
    spelling = "ATTENTION",
    grammar = "ATTENTION",
    punctuation = "ATTENTION",
    style = "ADVISORY",
    chktex = "ATTENTION",
    overfull = "ATTENTION",
    underfull = "ADVISORY",
    font_glyph = "CRITICAL",
    compiler_warning = "ATTENTION",
    compiler_info = "ADVISORY",
    texlab_structural = "ATTENTION",
    unknown = "ATTENTION",
  },
}

-- Section grouping used by the unified Trouble pane.
M.writing_categories = {
  mechanical_typos = true,
  spelling = true,
  grammar = true,
  punctuation = true,
  style = true,
}

-- Narrow compiler-message patterns. Messages are lowercased before matching
-- with Lua patterns. Keep these specific: prefer explicit rule identifiers
-- where a producer supplies them, and only pattern-match when compiler
-- output leaves no stable code.
M.compiler_patterns = {
  missing_file = {
    "file [^\n]- not found",
    "file [^\n]- cannot be found",
    "no file [^\n]-",
    "unable to load picture",
    "could not find [^\n]- file",
    "missing file",
  },
  undefined_command = {
    "undefined control sequence",
    "control sequence [^\n]- undefined",
    "unknown control sequence",
  },
  font_glyph = {
    "missing character",
    "font warning",
    "font shape",
    "font [^\n]- not loadable",
    "font [^\n]- not found",
    "there is no [^\n]- in font",
  },
  overfull = {
    "^overfull",
    "overfull \\hbox",
    "overfull \\vbox",
  },
  underfull = {
    "^underfull",
    "underfull \\hbox",
    "underfull \\vbox",
  },
  unfinished_placeholders = {
    "placeholder",
    "unfinished",
    "%f[%a]todo%f[%A]",
    "%f[%a]fixme%f[%A]",
    "%f[%a]xxx%f[%A]",
    "%f[%a]tbd%f[%A]",
  },
  agent_citations = {
    "agent[%s_%-]+mark",
    "agent[%s_%-]+cit",
    "agentcitation",
    "agentmark",
    "cit[%a]*[%s_%-]+agent",
  },
  missing_exhibits = {
    "exhibit[^\n]-not found",
    "exhibit[^\n]-missing",
    "exhibit[^\n]-undefined",
    "missing[^\n]-exhibit",
    "record[^\n]-not found",
    "record[^\n]-missing",
    "record[^\n]-undefined",
    "missing[^\n]-record",
  },
  unresolved_references = {
    "undefined reference",
    "reference[^\n]-undefined",
    "undefined citation",
    "citation[^\n]-undefined",
    "undefined label",
    "label[^\n]-undefined",
    "there were undefined references",
    "unresolved reference",
    "unresolved citation",
    "unresolved label",
  },
}

-- LTeX+ / LanguageTool classification. LanguageTool rule identifiers are
-- matched case-insensitively. When nothing reliably identifies grammar vs
-- punctuation vs style, policy.lua defaults to ordinary prose feedback
-- (grammar category, still visible per stage policy).
M.ltex = {
  spelling_codes = {
    "morfologik",
    "spell",
    "hunspell",
  },
  spelling_messages = {
    "possible spelling mistake",
    "spelling mistake",
  },
  style_codes = {
    "style",
    "wordiness",
    "redundan",
    "plain_english",
    "passive_voice",
    "concise",
    "sentence_length",
    "long_sentence",
  },
  punctuation_codes = {
    "punct",
    "quote",
    "bracket",
    "comma",
    "apostrophe",
    "hyphen",
    "dash",
    "double_period",
    "whitespace",
    "spacing",
  },
  punctuation_messages = {
    "punctuation",
    "unpaired",
    "quotation mark",
    "comma",
    "apostrophe",
    "hyphen",
  },
  -- Explicit LanguageTool rule-id overrides, e.g.:
  --   en_whitespace_after = "punctuation",
  -- Keys are compared lowercased.
  rule_categories = {},
}

-- ChkTeX classification / future warning-number exceptions. Keys are
-- warning numbers as strings (e.g. "1"). Default category is "chktex".
M.chktex = {
  category_overrides = {},
}

-- TexLab diagnostic codes used by the narrow USLEGAL citation filter.
M.texlab = {
  undefined_citation_code = 11,
  undefined_citation_message = "Undefined reference",
  undefined_label_code = 10,
}

-- Future extension points for structured USLEGAL support. These are
-- intentionally empty/no-op in this first classification/presentation pass;
-- populate them when USLEGAL-specific semantics are verified:
--   * uslegal_commands: classify USLEGAL macros (structured metadata etc.)
--   * structured_metadata_commands: metadata-producing macros
--   * citation_macros: USLEGAL citation-producing macros
--   * prose_macros: macros whose arguments contain prose
--   * legal_terms: domain terminology (for future dictionaries/rules)
M.uslegal_commands = {}
M.structured_metadata_commands = {}
M.citation_macros = {
  "cite",
  "createcase",
  "createstatute",
  "createfiling",
  "createExhibit",
}
M.prose_macros = {}
M.legal_terms = {}

-- Preamble parsing bounds and edit re-check threshold (performance guard).
M.max_preamble_lines = 2000
M.max_preamble_bytes = 1024 * 1024
M.preamble_edit_recheck_lines = 400

-- Display tuning for navigation/float explanation.
M.explain_header = "USLEGAL diagnostics"

return M
