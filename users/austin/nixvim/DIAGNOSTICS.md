# USLEGAL Diagnostics (Nixvim)

This feature adds a stage-aware diagnostic presentation layer for
recognized USLEGAL LaTeX documents in Neovim. It is deliberately scoped:
ordinary LaTeX documents and all other filetypes keep their existing
Neovim/VimTeX behavior.

No new plugin, external service, or personal dictionary is introduced.
The existing VimTeX, TexLab, LTeX+ / LanguageTool, ChkTeX, Typos, native
spell, and Trouble setup remains installed and enabled.

## Architecture

Implementation lives in `users/austin/nixvim/diagnostics/` and is loaded
into the Nixvim generated configuration through `package.preload`
(`users/austin/nixvim/diagnostics.nix`). No repository-relative runtime
path or user home path is referenced by the loaded Lua.

| File             | Responsibility                                                                                                                                             |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `config.lua`     | Single user-tunable configuration: USLEGAL class allowlist, stage policy, classification patterns/rule overrides, and future extension points              |
| `document.lua`   | Pure Lua bounded preamble parsing and USLEGAL document/stage identification                                                                                |
| `policy.lua`     | Pure Lua categories, stage priorities, visibility, classification, and the narrow TexLab citation filter                                                   |
| `context.lua`    | VimTeX main-document resolution, per-main-document cached stage/context, project membership, invalidation, cleanup, and per-document compilation snapshots |
| `collect.lua`    | Builds unified presentation records from the VimTeX compile snapshot and native diagnostics in project scope                                               |
| `vimtex.lua`     | VimTeX compilation event handling, quickfix snapshot capture, native quickfix preservation for ordinary LaTeX, and `<localleader>le` dispatch              |
| `trouble.lua`    | Custom Trouble sources/modes driving, pane open/close/refresh, automatic opening, focus behavior, title/winbar stage indicator                             |
| `navigation.lua` | Buffer-local USLEGAL mappings, combined stage-visible navigation, on-demand explanation float                                                              |
| `init.lua`       | One-time setup and buffer-aware diagnostic display configuration                                                                                           |

`diagnostics.nix` imports the module into `default.nix`; `plugins.nix`
defines the two custom Trouble modes and sets `vimtex_quickfix_mode = 0`
(quickfix collection stays enabled). No flake inputs or dependencies were
changed.

`diagnostics/init.lua` wraps initialization in bounded `xpcall` error
handling. If initialization fails, the error is reported and VimTeX's
native quickfix behavior (`quickfix_mode = 2` plus the previous
Underfull/Overfull filter) is restored so compiler feedback is not lost.
A Lua error in a runtime event handler is reported and falls back to
native quickfix display for that compile; it does not break Neovim
startup or ordinary editing.

## Diagnostic producers and responsibilities

| Producer             | Responsibility                                                                                                       |
| -------------------- | -------------------------------------------------------------------------------------------------------------------- |
| VimTeX / LuaLaTeX    | Actual compilation results, USLEGAL package output, missing files, compiler errors/warnings, layout problems         |
| TexLab               | Structural understanding, completion/navigation, genuine unresolved labels/references, useful structural diagnostics |
| LTeX+ / LanguageTool | Grammar, word usage, punctuation, prose spelling, style observations                                                 |
| ChkTeX (nvim-lint)   | LaTeX source conventions and technical linting                                                                       |
| Typos (nvim-lint)    | Mechanical spelling/typo findings                                                                                    |
| Native Neovim spell  | Immediate lightweight editing feedback (unchanged)                                                                   |
| Trouble              | Unified presentation and navigation                                                                                  |

The feature fronts/classifies existing results; it does not disable
producers, remove diagnostics from Neovim, rewrite diagnostic severity,
or alter the existing LanguageTool endpoint/language/checkFrequency.

## Unified Trouble interface

One Trouble pane is shared for the active USLEGAL document. Manual toggle
(`<leader>xx`/`<leader>xa`) opens the pane even when there are no current
findings; empty sections are suppressed by Trouble and are not rendered.
Automatic opening only occurs for stage-visible compiler findings.

Exactly five sections are defined, in this order, in one pane:

1. **COMPILATION** — VimTeX/LuaLaTeX findings about compiling or producing
   the document: actual compiler errors, undefined control sequences,
   missing files/packages, syntax failures, USLEGAL validation errors,
   unfinished placeholders, missing/invalid metadata, non-citation
   cross-reference problems, package warnings, font/glyph problems, and
   stage-visible Overfull/Underfull box findings. Citation-specific findings
   are excluded here (they go to CITATION).
2. **CITATION** — Missing/undefined citations, broken citation forms,
   generation failures, invalid options, required pincites, agent-marked
   citations, unsupported agent/verification warnings, citation-specific
   record/exhibit problems, and genuine citation-specific compiler or
   language-server findings. Ordinary LaTeX labels/figures are not
   automatically treated as citation errors.
3. **SPELLING** — Word-level mechanical findings: Typos diagnostics,
   LTeX+/LanguageTool spelling rule diagnostics (for example
   `MORFOLOGIK_RULE_EN_US` and locale variants), and other reliably
   identified spelling findings. Native Neovim spell highlighting is
   preserved and is not duplicated into this section.
4. **WRITING** — Grammar, agreement, word usage, repeated words,
   punctuation, sentence construction, capitalization, and style
   recommendations from LTeX+/LanguageTool. LanguageTool findings are not
   put in SPELLING unless reliably identified as spelling; an ambiguous
   prose finding stays here.
5. **TECHNICAL** — ChkTeX recommendations (including spacing around
   citation commands), LaTeX source conventions, non-citation TexLab
   structural diagnostics, and other editor/technical findings.

Both custom modes use the same order and sources:
`uslegal` (`compilation`, `citation`, `spelling`, `writing`, `technical`)
and `uslegal_all` (`all_*` equivalents). Trouble suppresses empty sections
automatically; no placeholder headings are generated for empty sections.
Within ordinary sections items sort by stage priority rank, then document
position. Within **CITATION** the internal order is:

1. Missing or undefined citations.
2. Broken citation forms, generation failures, invalid options, and
   required pincites.
3. Other citation errors (including citation record/exhibit problems).
4. Agent-marked citations and verification warnings.
5. Other citation advisories.

Existing priority and document ordering are secondary criteria within
comparable groups. The window title/winbar shows the recognized stage, e.g.
`USLEGAL · REVIEW`; the inventory shows `USLEGAL · REVIEW · ALL`.

- Ordinary view mode: `uslegal`
- Comprehensive inventory mode: `uslegal_all`

Message, basename/file, position, producer, and available rule code are
shown. The pane uses a bottom split of bounded height; automatic preview is
disabled. No second diagnostic window or native quickfix window is opened
for USLEGAL compiles.

### Section classification model

Producer, category, display section, display priority, stage visibility,
original severity, and automatic-opening eligibility are separate concepts.
`policy.section_for(category, producer)` (backed by `config.section_order`,
`config.section_by_category`, and `config.section_producer_overrides`) is the
single helper assigning each record to exactly one section; producer alone
does not choose the section. Unknown categories fall back visibly to
TECHNICAL rather than being dropped. Original diagnostic severity, source,
code, filename, position, and raw metadata are preserved.

### Citation detection

Compiler/language-server citation messages are classified with specific
patterns in `config.citation_patterns` (normalized for case, whitespace/line
wrapping, LaTeX quoting, and package prefixes such as `uslegal_citation`).
Recognized forms include confirmed USLEGAL forms such as `No citation 'KEY'
found...`, `No citation index form found...`, `For 'KEY', no 'FORM' written
citation form found...`, `For 'KEY' no citation option 'OPTION' found...`,
`Failed to generate citation key...`, `citation_select failed!`,
`Citations require pincite...`, agent-marked citation warnings, unsupported
agent values, plus conventional `Citation 'KEY' undefined`, `Undefined
citation`, and `There were undefined citations` forms.

Missing/broken/verification citation categories remain visible in every stage;
agent-marked citations retain the existing stage-aware behavior (deferred in
rough/proof, attention in review, critical in final). Actual compiler errors
are not hidden even if their text matches a normally deferred category. LTeX
prose messages that merely mention "citation" stay in WRITING; ChkTeX spacing
findings mentioning a citation command stay in TECHNICAL.

The narrow TexLab USLEGAL false-positive suppression remains unchanged
(`code == 11` + `"Undefined reference"` only); genuine non-citation TexLab
labels/references remain TECHNICAL.

### Document scope

The view is built for the active USLEGAL main document:

- Compiler findings come from that document's per-main VimTeX snapshot,
  and include genuinely referenced support/package paths.
- LTeX+/Typos/TexLab/ChkTeX diagnostics are limited to buffers that belong
  to the VimTeX project (main document or known included files, verified
  by canonical path/VimTeX project membership).
- Unrelated legal matters, unrelated TeX files, and programming buffers
  are not included.
- Per-main-document state means two open documents keep independent
  stages and compile results. A background compile for document A updates
  A's cached snapshot and does not replace document B's visible view.

### Compilation snapshot and quickfix

Global `vimtex_quickfix_mode = 0` disables VimTeX's automatic native
quickfix presentation while keeping VimTeX's quickfix parser and
collection active. The previous global Underfull/Overfull filter was
removed so the parser retains layout findings:

- USLEGAL rough/review defers routine box findings in the ordinary view,
  proof/final expose them, and the inventory can inspect them.
- Ordinary LaTeX keeps the previous user-facing filter behavior: the
  dispatcher filters the VimTeX quickfix list before native display, and
  the `<localleader>le` wrapper applies the same filter when reopening
  VimTeX errors on ordinary LaTeX.
- For ordinary LaTeX the dispatcher reproduces VimTeX mode 2 behavior:
  open native quickfix on errors (or warnings when
  `vimtex_quickfix_open_on_warning` is enabled) without stealing focus,
  and close a VimTeX quickfix window after a clean compile. It does not
  close a quickfix window whose current list is not VimTeX's.
- The global quickfix list is not filtered or overwritten for USLEGAL
  presentation; Trouble reads a document-scoped snapshot captured
  synchronously on compile completion. Captures verify the quickfix title
  is VimTeX's and detect stale lists by comparing the pre-compile list
  id/title/changedtick.
- If a failed compile leaves no usable parsed entries, VimTeX's emergency
  compiler-output behavior is preserved.
- `<leader>xQ` / `<leader>xL` / `:copen` remain available for raw/global
  quickfix/quickfix-list access, and `<localleader>lo` remains VimTeX's
  compiler output.

Note: VimTeX's standard log parser does not emit every possible log
message (for example some missing-character forms may vary by engine/
parser version). The inventory only shows findings actually published by
producers/parsers; it does not invent warnings.

### TexLab citation suppression

USLEGAL citation keys come from custom commands (`\createcase`,
`\createstatute`, `\createfiling`, `\createExhibit`, `\cite`, etc.) rather
than BibTeX. The TexLab `textDocument/publishDiagnostics` handler drops
only the observed false positive:

- `code == 11`
- `message == "Undefined reference"`

It resolves USLEGAL membership through the main-document context (so
included files work and unloaded buffers do not need the word "uslegal"
in them). It does not suppress code 10 (`UndefinedLabel`), other codes,
or other messages, and it leaves ordinary LaTeX documents untouched.

### Duplicate handling

In the ordinary view, exact TexLab duplicates of a visible VimTeX
compiler finding are omitted at presentation time using canonical file
path + line + normalized message (whitespace/case/trailing punctuation
normalized). This is intentionally conservative: different messages on
the same line remain separate.

Typos and LTeX spelling findings are not aggressively deduplicated by line
number; when both identify an apparent misspelling, both may remain visible
rather than risk discarding a useful correction. The comprehensive inventory
retains producer overlap so duplicates/overlaps can be investigated.
Original diagnostics/quickfix results are not destroyed.

## USLEGAL document identification and stages

Recognized classes (allowlist in `config.lua`):

- `uslegal_motionpackage`
- `uslegal_pleading`
- `uslegal_appellatebrief`
- `uslegal_discovery`
- `uslegal_letter`
- `uslegal_blank`

Legacy `legallatex-*` classes and unknown future `uslegal_*` names are
not classified as USLEGAL until explicitly added; they use ordinary
Neovim behavior.

Recognition parses only the bounded preamble (up to 2000 lines/1 MiB and
stopping at `\begin{document}`), strips TeX comments (including
commented-out declarations and commented-out version options), handles
multiline `\documentclass`, nested braces/options, braced literal values,
and whitespace around `=`. It does not execute TeX, scan directories, or
search for arbitrary "uslegal" text.

Stages:

- `rough`, `review`, `proof`, `final`
- Missing `version` option defaults to `rough`.
- Recognized literal version uses the declared stage.
- Dynamic/unresolvable version keeps USLEGAL identification with stage
  `unknown`; presentation uses a comprehensive conservative fallback
  (all categories visible, no deferred suppression) and the title shows
  `UNKNOWN STAGE`.
- Main-document identity comes from VimTeX (`b:vimtex.tex/root` and
  project sources); included files without a `documentclass` inherit
  their main document's class/stage. If the main document cannot be
  identified reliably (for example an unresolved fallback fragment),
  ordinary behavior applies until context becomes available.
- Main-document source prefers unsaved loaded buffer contents and falls
  back to a bounded read from disk when the main file is not loaded.
- Context is cached per main document keyed by buffer changedtick or file
  stat, and invalidated/re-evaluated on VimTeX init, buffer enter/open,
  saves of main/included files, relevant preamble edits, and VimTeX quit.
  Edits deep in the document body do not trigger preamble parsing.

## Stage-aware policy

Initial presentation priorities (edit in `config.lua`):

| Category                 | rough     | review    | proof     | final     |
| ------------------------ | --------- | --------- | --------- | --------- |
| Compilation errors       | CRITICAL  | CRITICAL  | CRITICAL  | CRITICAL  |
| Missing files            | CRITICAL  | CRITICAL  | CRITICAL  | CRITICAL  |
| Undefined commands       | CRITICAL  | CRITICAL  | CRITICAL  | CRITICAL  |
| USLEGAL errors           | CRITICAL  | CRITICAL  | CRITICAL  | CRITICAL  |
| Missing/undefined citations | CRITICAL | CRITICAL | CRITICAL | CRITICAL |
| Broken citation forms/options/pincites | ATTENTION | ATTENTION | ATTENTION | ATTENTION |
| Other citation errors/verification | ATTENTION | ATTENTION | ATTENTION | ATTENTION |
| Citation advisories      | ADVISORY  | ADVISORY  | ADVISORY  | ADVISORY  |
| Unfinished placeholders  | DEFERRED  | ATTENTION | ATTENTION | CRITICAL  |
| Agent-marked citations   | DEFERRED  | ATTENTION | DEFERRED  | CRITICAL  |
| Unresolved references    | ATTENTION | ATTENTION | ATTENTION | CRITICAL  |
| Missing exhibits/records | ATTENTION | ATTENTION | ATTENTION | CRITICAL  |
| Mechanical typos         | ADVISORY  | ATTENTION | ATTENTION | ATTENTION |
| Spelling                 | ADVISORY  | ATTENTION | ATTENTION | ATTENTION |
| Grammar                  | ADVISORY  | ATTENTION | ATTENTION | ATTENTION |
| Punctuation              | DEFERRED  | ADVISORY  | ATTENTION | ATTENTION |
| Style suggestions        | DEFERRED  | ADVISORY  | ADVISORY  | ADVISORY  |
| ChkTeX recommendations   | DEFERRED  | ADVISORY  | ATTENTION | ATTENTION |
| Overfull boxes           | DEFERRED  | DEFERRED  | ATTENTION | ATTENTION |
| Underfull boxes          | DEFERRED  | DEFERRED  | ADVISORY  | ADVISORY  |
| Font/glyph problems      | ATTENTION | ATTENTION | ATTENTION | CRITICAL  |

Additional visible categories (`compiler_warning`, `compiler_info`,
`texlab_structural`, `unknown`) keep unclassified findings visible;
unknown diagnostics are not hidden in this first pass. Actual compilation
errors are never downgraded to a deferred category because their message
mentions a deferred subject. USLEGAL-emitted severity is respected.
DEFERRED only omits items from the ordinary stage-aware view; it never
deletes producer diagnostics or prevents inventory inspection.

## Keyboard mappings

For recognized USLEGAL documents (main or included buffers):

| Mapping           | Behavior                                                                                                                                                                                                     |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `<leader>xx`      | Toggle the unified USLEGAL Trouble pane (ordinary view). If open, closes it                                                                                                                                  |
| `<leader>xf`      | Toggle focus between the document and the diagnostic pane; opens/focuses without recreating; returns to the remembered originating window (validated, with fallback). Works inside the custom Trouble buffer |
| `<leader>xa`      | Toggle comprehensive inventory (`uslegal_all`) for the document; reuses the same pane; toggles back to ordinary view                                                                                         |
| `<leader>xd`      | On-demand diagnostic explanation at the cursor, including source and rule code where available; includes stage-deferred findings too                                                                         |
| `[d` / `]d`       | Previous/next stage-visible finding across the project's combined findings (compiler quickfix + native diagnostics), respecting counts; skips deferred/unrelated findings                                    |
| `<localleader>le` | Open/toggle unified USLEGAL pane (for ordinary LaTeX this preserves VimTeX errors toggle with the existing layout filter)                                                                                    |

All other existing mappings are preserved:

- `<leader>xQ` — ordinary Trouble quickfix list
- `<leader>xL` — ordinary Trouble location list
- `<leader>xl` — nvim-lint manual invocation
- `<leader>xX` — existing current-buffer Trouble diagnostics view
- `<localleader>ll`, `<localleader>lS`, `<localleader>lo` — VimTeX
  continuous compile, single-shot compile, compiler output

Trouble buffer keeps `j`/`k` next/prev plus standard commands (`Enter`,
`o`, `q`, `r`, `?`, `i`) and normal Neovim window navigation. No new
splits are created for ordinary jumps.

## Automatic opening, focus, and closing

- Clean successful USLEGAL compile with no stage-visible compiler
  findings: Trouble is not opened.
- Automatic opening eligibility is based on finding **origin** and stage
  visibility, not display section: if at least one stage-visible finding
  came from the current VimTeX compilation snapshot (including compiler
  findings displayed under CITATION), Trouble opens automatically without
  stealing focus, moving the cursor, entering insert-window behavior, or
  jumping to a finding.
- A missing citation or agent-marked citation warning (when stage-visible)
  is a compiler finding and qualifies for automatic opening; LanguageTool/
  Typos/ChkTeX/TexLab editor diagnostics do not, even if they land in
  CITATION or SPELLING.
- If Trouble is already open, it refreshes in place (one pane, no second
  window). A background compile for another document updates only that
  document's snapshot and does not replace the visible document's view.
- Rough/review compile with only deferred layout warnings does not open
  Trouble automatically.
- LanguageTool, ChkTeX, and Typos diagnostics changes refresh an already
  open pane but never open a closed one (no opening from generic
  `DiagnosticChanged`).
- An automatically opened pane may close after all visible findings are
  resolved only when no visible findings remain, the user has not focused/
  interacted with the pane, and focus is still in the document. Manually
  opened panes stay open until closed. Closing a pane manually suppresses
  immediate auto-reopen for the same unchanged finding fingerprint;
  different findings allow auto-open again.
- `<leader>xx`/`<leader>xa`/`<leader>xf` manually control focus/visibility;
  `<leader>xf` remembers a validated originating window and falls back to
  a sensible non-Trouble window if the original split was closed.

## Customizing

Edit `users/austin/nixvim/diagnostics/config.lua`:

- Stage policy/priorities: `M.policy` (`rough`/`review`/`proof`/`final`
  tables). This is the primary knob for what is prominent per stage.
- Add future USLEGAL classes: add the exact class name to
  `M.document_classes` (and update tests/docs if desired).
- Display sections and order: `M.section_order`,
  `M.section_by_category`, `M.section_producer_overrides`.
- Citation detection and internal order: `M.citation_patterns`,
  `M.citation_package_prefixes`, `M.citation_rank_by_category`.
- Automatic opening origin rule: `M.auto_open_origins`.
- Classification patterns: `M.compiler_patterns` and citation patterns.
- LanguageTool rule-specific mappings: `M.ltex.rule_categories`
  (lowercase rule id keys) or adjust `spelling_codes`,
  `style_codes`, `punctuation_codes`.
- ChkTeX warning overrides: `M.chktex.category_overrides` (e.g.
  `["13"] = "punctuation"`).
- TexLab citation filter code/message values: `M.texlab` (keep narrow).
- Future USLEGAL semantic extension points (currently no-op placeholders):
  `M.uslegal_commands`, `M.structured_metadata_commands`,
  `M.citation_macros`, `M.prose_macros`, `M.legal_terms`. Populate these
  only when verified; avoid speculative command/dictionary changes.

Panel presentation/modes are defined in `users/austin/nixvim/plugins.nix`
under `plugins.trouble.settings.modes.uslegal` and `uslegal_all`.
Diagnostic display (no automatic virtual text/lines for USLEGAL; signs
only WARN/ERROR for USLEGAL; default virtual lines/decorations untouched
for other buffers) is configured once in `diagnostics/init.lua`.

Native spelling, LanguageTool settings, linter assignments, and save
behavior are intentionally unchanged.

## Editor presentation differences (USLEGAL only)

For recognized USLEGAL buffers:

- Automatic diagnostic virtual text and virtual lines are disabled (the
  primary document stays visually stable; no automatic explanation lines
  inserted under the cursor).
- Signs remain for errors/warnings; informational/style signs are
  suppressed.
- Meaningful underlines remain; full explanations are available via
  `<leader>xd` and Trouble.
- Severity sorting remains enabled.
- Other buffers retain their existing `virtual_lines.current_line`
  behavior; ordinary LaTeX/Neovim diagnostic navigation and mappings are
  unchanged.
- No diagnostic data is removed from Neovim to hide presentation.

## Troubleshooting

- **Missing findings**: check `<leader>xa` inventory; it bypasses stage
  deferral. Ensure the buffer is recognized as the intended main/include
  project (`:VimtexInfo` shows project/source files). If stage is
  `UNKNOWN STAGE`, dynamic/unsupported version option is in use and the
  conservative fallback shows all categories.
- **Duplicate findings**: expected in inventory by design (producer
  overlap). Ordinary view only removes exact TexLab duplicates of VimTeX
  findings; other overlaps remain visible deliberately. Investigate with
  `i` in Trouble to inspect the underlying record.
- **No automatic Trouble on warnings**: check stage policy (rough/review
  defers Underfull/Overfull), and confirm VimTeX compile events fired
  (`g:vimtex_quickfix_mode` remains `0`, collection enabled). Raw
  compiler output is still available with `<localleader>lo`.
- **Ordinary LaTeX changed unexpectedly**: it should not; ensure the file
  is a real USLEGAL class declaration (not `legallatex-*`/unknown) and
  that its main document is reliably resolved by VimTeX. Ordinary
  compiles still open native quickfix without focus stealing and keep the
  layout filter.
- **Initialization error**: a notification appears and VimTeX native
  quickfix mode is restored; ordinary compiler feedback remains usable.

### Known limitations

- Compiler categories depend on VimTeX's parsed messages and narrowly
  scoped patterns where explicit codes are unavailable; unusual engine
  messages may remain `compiler_warning`/`unknown` (still visible).
- Citation detection is pattern/package-prefix based (with package prefix
  `uslegal_citation` as a fallback for otherwise unrecognized citation
  package messages). Unusual new phrasings not matching the configured
  patterns may appear as generic compiler warnings until `citation_patterns`
  is extended; they are never silently dropped.
- Spelling detection relies on LTeX/LanguageTool rule identifiers (locale
  variants supported) or reliable spelling wording when metadata is absent;
  ambiguous prose findings remain in WRITING. Native Neovim spell highlights
  are not imported as diagnostics, and Typos/LTeX spelling overlaps are not
  aggressively deduplicated.
- LTeX does not always expose enough structure to separate grammar,
  punctuation, and style; ambiguous LTeX findings default to grammar
  (ordinary prose feedback).
- TexLab/VimTeX duplicate removal uses exact path/line/normalized message
  matching; near-duplicates with different wording are intentionally kept.
- Document identification is bounded to the preamble; declarations after
  the bound/after `\begin{document}` or generated dynamically are not
  resolved (dynamic versions produce the conservative unknown-stage
  fallback).
- No directory scanning or TeX execution is performed; included-file
  membership relies on VimTeX project information.
- No persistent log of document content is created.

## Tests

Isolated synthetic tests (no user config/plugins/network/private docs):

```bash
cd ~/Documents/90__CONFIG/NIX
nvim --clean --headless -u NONE -i NONE \
  --cmd 'set packpath=' \
  --cmd 'lua vim.o.runtimepath = vim.env.VIMRUNTIME' \
  --cmd 'set noloadplugins' \
  -l users/austin/nixvim/tests/uslegal_diagnostics_test.lua
```

They cover all six classes/four stages, default/multiline/braced/commented/
dynamic version parsing, article/legacy/unknown class rejection, included
file inheritance, stage transitions, simultaneous documents, stage policy,
classification, inventory/deferral, narrow TexLab suppression, and
presentation dedupe. The repository also checks Nix syntax separately
(`nix-instantiate --parse ...`) and `git diff --check`.

## Manual validation after activation (user)

The system is not switched by the agent. After reviewing and activating
Monaco manually (e.g. `darwin-rebuild switch --flake .#monaco`), verify:

1. Clean USLEGAL compile does not open Trouble; error/warning opens pane
   without stealing focus.
2. Compiling while Trouble is open refreshes in place; resolving findings
   refreshes/clears stale compiler findings.
3. Rough layout-only compile stays closed; proof/final shows layout
   findings via ordinary view/inventory (`<leader>xa`).
4. Switching two USLEGAL docs shows the correct per-document stage and
   findings; background compile does not overwrite the other view.
5. Ordinary article error still opens normal quickfix; Python/Nix buffers
   keep existing diagnostics/mappings.
6. `<leader>xx`, `<leader>xf` (repeatedly from doc and Trouble),
   `<leader>xa`, `<leader>xd`, `[d`/`]d`, `<localleader>le`,
   `<localleader>lo`, `<leader>xQ/L/X/xl` behave as described.
7. An unrelated quickfix-producing tool does not corrupt USLEGAL snapshots.
8. Compile while editing an included file still associates results with
   the correct main document.
9. Compile a document with only a missing-citation compiler warning: Trouble
   opens automatically and shows CITATION (with CITATION after COMPILATION
   when both populated). Spelling-only editor diagnostics do not auto-open.
10. Confirm empty sections are not rendered and the five section order is
    `COMPILATION, CITATION, SPELLING, WRITING, TECHNICAL` in both `uslegal`
    and `<leader>xa` inventory views.

## Disable / revert

To disable through Nix without deleting files:

1. Remove `(import ./diagnostics.nix)` from
   `users/austin/nixvim/default.nix`.
2. In `users/austin/nixvim/plugins.nix`:
   - remove the `uslegal` / `uslegal_all` entries from
     `plugins.trouble.settings.modes` (optional; unused modes are harmless),
   - remove `quickfix_mode = 0;` and restore
     `quickfix_ignore_filters = [ "Underfull" "Overfull" ];` under
     `plugins.vimtex.settings` for the previous filtering behavior,
   - optionally restore the previous TexLab handler if desired (the
     improved handler is harmless when the diagnostics module is absent;
     it checks availability and does nothing).
3. Re-activate manually. No system state was modified by the agent.
