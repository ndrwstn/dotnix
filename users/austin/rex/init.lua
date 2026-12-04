-- tv_project_init
--
-- TV owns project discovery and layout definitions. This action only turns a
-- versioned JSON spec into a Rex session. It deliberately contains no project
-- paths or project names.

local SPEC_VERSION = 1
local MAX_IDEMPOTENCY_KEY = 128
local SHELL_FLAVOR = "com.superlogical.terminal.shell"

local function fail(code, message, details)
	return {
		ok = false,
		error = {
			code = code,
			message = message,
			details = details or {},
		},
	}
end

local function is_table(value)
	return type(value) == "table"
end

local function normalize_path(path)
	path = path:gsub("//+", "/")
	if #path > 1 then
		path = path:gsub("/+$", "")
	end
	return path
end

local function join_path(base, child)
	if child == nil or child == "" then
		return base
	end
	if child:sub(1, 1) == "/" then
		return normalize_path(child)
	end
	if base:sub(-1) == "/" then
		return base .. child
	end
	return base .. "/" .. child
end

local function is_directory(path)
	local result = rex.exec({ "sh", "-c", 'test -d "$1"', "tv_project_init", path }, { timeout = 5 })
	return result ~= nil and result.ok
end

local function command_exists(command)
	-- Match the login environment Rex uses for terminal commands. If neither
	-- shell can answer, assume the command exists and let Rex report the failure.
	for _, shell in ipairs({ "zsh", "sh" }) do
		local result = rex.exec(
			{ shell, "-lc", 'command -v -- "$1" >/dev/null 2>&1', "tv_project_init", command },
			{ timeout = 5 }
		)
		if result ~= nil then
			return result.ok
		end
	end
	return true
end

local function missing_command_shell(command, cwd)
	local message = "tv: command not found: " .. command .. "\ntv: starting shell in " .. cwd
	return {
		"sh",
		"-c",
		'printf "%s\\n" "$1" >&2; exec "${SHELL:-/bin/sh}" -l',
		"tv_project_init",
		message,
	}
end

local function block_label(block)
	if type(block.label) == "string" and block.label ~= "" then
		return block.label
	end
	if is_table(block.command) and type(block.command[1]) == "string" then
		return block.command[1]
	end
	return "shell"
end

local function build_block(block, base, window_label, warnings, block_meta)
	if not is_table(block) then
		return nil, fail("bad_spec", "layout block must be a table", {
			window = window_label,
		})
	end

	if block.cwd ~= nil and type(block.cwd) ~= "string" then
		return nil,
			fail("bad_spec", "block.cwd must be a string", {
				window = window_label,
				block = block_label(block),
			})
	end
	if block.shell ~= nil and type(block.shell) ~= "string" then
		return nil,
			fail("bad_spec", "block.shell must be a string", {
				window = window_label,
				block = block_label(block),
			})
	end
	if block.keep_open ~= nil and type(block.keep_open) ~= "boolean" then
		return nil,
			fail("bad_spec", "block.keep_open must be a boolean", {
				window = window_label,
				block = block_label(block),
			})
	end

	local command = block.command
	if command ~= nil then
		if not is_table(command) then
			return nil,
				fail("bad_spec", "block.command must be an array", {
					window = window_label,
					block = block_label(block),
				})
		end
		for _, part in ipairs(command) do
			if type(part) ~= "string" then
				return nil,
					fail("bad_spec", "block.command entries must be strings", {
						window = window_label,
						block = block_label(block),
					})
			end
		end
		if #command == 0 then
			command = nil
		end
	end

	local cwd = join_path(base, block.cwd)
	if not is_directory(cwd) then
		return nil,
			fail("cwd_missing", "block cwd does not exist: " .. cwd, {
				window = window_label,
				block = block_label(block),
				cwd = cwd,
			})
	end

	local options = { cwd = cwd }
	local original_command = command and command[1] or nil

	if command ~= nil then
		if not command_exists(command[1]) then
			warnings[#warnings + 1] = {
				code = "command_missing",
				window = window_label,
				block = block_label(block),
				command = command[1],
				cwd = cwd,
				replaced_with_shell = true,
				message = command[1] .. " was not found; opened a shell instead",
			}
			options.command = missing_command_shell(command[1], cwd)
		else
			options.command = command
		end
	end

	if block.shell ~= nil then
		options.shell = block.shell
	end
	if block.keep_open == true then
		options.exit = { on_completion = false }
	end

	block_meta[#block_meta + 1] = {
		label = block_label(block),
		requested_cwd = cwd,
		original_command = original_command,
	}

	return rex.layout.block({
		flavor = SHELL_FLAVOR,
		options = options,
		label = block.label,
	})
end

local function build_layout(node, base, window_label, warnings, block_meta)
	if not is_table(node) then
		return nil, fail("bad_spec", "layout must be a table", {
			window = window_label,
		})
	end

	if node.block ~= nil then
		return build_block(node.block, base, window_label, warnings, block_meta)
	end

	if node.split ~= nil then
		local direction = node.split
		if direction ~= "horizontal" and direction ~= "vertical" then
			return nil,
				fail("bad_spec", "split must be horizontal or vertical", {
					window = window_label,
					split = direction,
				})
		end

		local ratio = node.ratio
		if ratio == nil then
			ratio = 0.5
		end
		if type(ratio) ~= "number" or ratio <= 0 or ratio >= 1 then
			return nil,
				fail("bad_spec", "split ratio must be between 0 and 1", {
					window = window_label,
					ratio = ratio,
				})
		end

		local before, before_err = build_layout(node.before, base, window_label, warnings, block_meta)
		if before == nil then
			return nil, before_err
		end

		local after, after_err = build_layout(node.after, base, window_label, warnings, block_meta)
		if after == nil then
			return nil, after_err
		end

		if direction == "horizontal" then
			return rex.layout.horizontal(ratio, before, after)
		end
		return rex.layout.vertical(ratio, before, after)
	end

	return nil, fail("bad_spec", "layout must contain block or split", {
		window = window_label,
	})
end

local function build_windows(spec, warnings)
	local windows = spec.windows
	if windows == nil or #windows == 0 then
		windows = {
			{ label = "shell", layout = { block = {} } },
		}
	end

	local built = {}
	local meta = {}

	for _, window in ipairs(windows) do
		if not is_table(window) then
			return nil, nil, fail("bad_spec", "window must be a table")
		end
		if window.label ~= nil and type(window.label) ~= "string" then
			return nil, nil, fail("bad_spec", "window.label must be a string")
		end

		local window_meta = {}
		local layout, err =
			build_layout(window.layout or { block = {} }, spec.path, window.label, warnings, window_meta)
		if layout == nil then
			return nil, nil, err
		end

		built[#built + 1] = {
			window_label = window.label,
			layout = layout,
		}
		meta[#meta + 1] = window_meta
	end

	return built, meta
end

local function find_session(label)
	local sessions, err = rex.call("session.list", {})
	if sessions == nil then
		return nil, nil, 0, err
	end

	local matches = {}
	for _, session in ipairs(sessions.sessions or {}) do
		if session.label == label then
			matches[#matches + 1] = session
		end
	end

	if #matches == 0 then
		return nil, nil, 0
	end
	if #matches > 1 then
		return nil, nil, #matches
	end
	return matches[1], nil, 1
end

local function attach_session(session_id, warnings)
	local result, err = rex.call("session.attach", { session_id = session_id })
	if result == nil then
		warnings[#warnings + 1] = {
			code = "attach_failed",
			message = "could not attach to the session",
			session_id = session_id,
			error = err,
		}
		return false
	end
	return true
end

local function session_windows(session_id)
	local view, err = rex.call("session.view", { session_id = session_id })
	if view == nil then
		return nil, err
	end

	local windows = {}
	for _, window in ipairs(view.windows or {}) do
		local blocks = {}
		for _, layer in ipairs(window.layers or {}) do
			for _, block in ipairs(layer.blocks or {}) do
				blocks[#blocks + 1] = {
					block_id = block.block_id,
					label = block.label,
				}
			end
		end
		windows[#windows + 1] = {
			window_id = window.window_id,
			label = window.label,
			blocks = blocks,
		}
	end

	return {
		active_window_id = view.active_window_id,
		windows = windows,
	}
end

local function contains(list, value)
	for _, item in ipairs(list) do
		if item == value then
			return true
		end
	end
	return false
end

local function compare_windows(view_windows, expected_windows)
	local actual_labels = {}
	local expected_labels = {}

	for _, window in ipairs(view_windows) do
		actual_labels[#actual_labels + 1] = window.label
	end
	for _, window in ipairs(expected_windows) do
		expected_labels[#expected_labels + 1] = window.window_label
	end

	local missing = {}
	local extra = {}
	for _, label in ipairs(expected_labels) do
		if label ~= nil and not contains(actual_labels, label) then
			missing[#missing + 1] = label
		end
	end
	for _, label in ipairs(actual_labels) do
		if label ~= nil and not contains(expected_labels, label) then
			extra[#extra + 1] = label
		end
	end

	local matches = #actual_labels == #expected_labels and #missing == 0 and #extra == 0

	return matches, missing, extra
end

local function focus_index(windows, focus)
	if focus == nil then
		return 1
	end
	if type(focus) == "number" and focus % 1 == 0 then
		if focus >= 1 and focus <= #windows then
			return focus
		end
		return nil
	end
	if type(focus) == "string" then
		for index, window in ipairs(windows) do
			if (window.window_label or window.label) == focus then
				return index
			end
		end
	end
	return nil
end

local function merge_block_meta(windows, meta)
	for window_index, window in ipairs(windows) do
		local window_meta = meta[window_index] or {}
		for block_index, block in ipairs(window.blocks or {}) do
			local expected = window_meta[block_index]
			if expected ~= nil then
				block.requested_cwd = expected.requested_cwd
				block.cwd = expected.requested_cwd
			end
		end
	end
end

local function created_windows(result, meta, expected_windows)
	local windows = {}
	for index, initial in ipairs(result.initial_windows or {}) do
		local blocks = {}
		local window_meta = meta[index] or {}
		for block_index, block_id in ipairs(initial.block_ids or {}) do
			local block = window_meta[block_index] or {}
			blocks[#blocks + 1] = {
				block_id = block_id,
				label = block.label,
				requested_cwd = block.requested_cwd,
				cwd = block.requested_cwd,
			}
		end
		windows[#windows + 1] = {
			window_id = initial.window_id,
			label = expected_windows[index] and expected_windows[index].window_label or nil,
			blocks = blocks,
		}
	end
	return windows
end

local SHELL_PROCESS_NAMES = {
	ash = true,
	bash = true,
	csh = true,
	dash = true,
	elvish = true,
	fish = true,
	ksh = true,
	mksh = true,
	nu = true,
	nushell = true,
	oksh = true,
	pdksh = true,
	pwsh = true,
	sh = true,
	tcsh = true,
	xonsh = true,
	yash = true,
	zsh = true,
}

local function process_basename(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return (name:match("([^/\\]+)$") or name):lower()
end

local function is_shell_name(name)
	local base = process_basename(name)
	return base ~= nil and SHELL_PROCESS_NAMES[base] == true
end

local function child_process_counts()
	local result, err = rex.exec({ "ps", "-eo", "pid=,ppid=" }, { timeout = 5 })
	if result == nil then
		return nil, err
	end
	if not result.ok then
		return nil, result.stderr ~= "" and result.stderr or "ps failed"
	end

	local counts = {}
	for line in result.stdout:gmatch("[^\n]+") do
		local pid, ppid = line:match("^%s*(%d+)%s+(%d+)")
		if pid ~= nil and ppid ~= nil then
			counts[ppid] = (counts[ppid] or 0) + 1
		end
	end
	return counts
end

local function is_idle_shell(session_id, block_id, child_counts)
	local process, err = rex.call("com.superlogical.terminal.process", {
		session_id = session_id,
		block_id = block_id,
	})
	if process == nil then
		return nil, err
	end

	local foreground = process.foreground
	local child = process.child

	-- No running process at all: the pane has no live work.
	if foreground == nil then
		return child == nil
	end

	local name = foreground.name or foreground.invoked_path
	if not is_shell_name(name) then
		return false
	end

	-- A nested shell has an outer shell as its child. A login wrapper is fine.
	if child ~= nil and is_shell_name(child.name) and child.pid ~= foreground.pid then
		return false
	end

	if child_counts == nil then
		return nil, "could not inspect the process tree"
	end
	if (child_counts[tostring(foreground.pid)] or 0) > 0 then
		return false
	end

	return true
end

local function discover_prunable_sessions(ctx, include_current)
	local sessions, list_err = rex.call("session.list", {})
	if sessions == nil then
		return nil, list_err
	end

	local child_counts, child_counts_err = child_process_counts()
	local candidates = {}
	local skipped = {}
	local errors = {}

	for _, session in ipairs(sessions.sessions or {}) do
		if not include_current and ctx.session_id ~= nil and session.session_id == ctx.session_id then
			skipped[#skipped + 1] = {
				label = session.label,
				session_id = session.session_id,
				reason = "current_session",
			}
		else
			local attached, attach_err = rex.call("session.attach", {
				session_id = session.session_id,
			})
			if attached == nil then
				errors[#errors + 1] = {
					code = "attach_failed",
					label = session.label,
					session_id = session.session_id,
					error = attach_err,
				}
			else
				local view, view_err = rex.call("session.view", {
					session_id = session.session_id,
				})
				local listed, list_blocks_err = rex.call("session.list_blocks", {
					session_id = session.session_id,
				})

				if view == nil or listed == nil then
					errors[#errors + 1] = {
						code = "inspect_failed",
						label = session.label,
						session_id = session.session_id,
						error = view_err or list_blocks_err,
					}
				else
					local windows = view.windows or {}
					local blocks = listed.blocks or {}
					local idle_shells = 0
					local all_idle = true

					for _, block in ipairs(blocks) do
						local idle, idle_err = is_idle_shell(session.session_id, block.block_id, child_counts)
						if idle == nil then
							errors[#errors + 1] = {
								code = "process_inspection_failed",
								label = session.label,
								session_id = session.session_id,
								block_id = block.block_id,
								error = idle_err or child_counts_err,
							}
							all_idle = false
							break
						end
						if not idle then
							all_idle = false
							break
						end
						idle_shells = idle_shells + 1
					end

					if all_idle then
						candidates[#candidates + 1] = {
							label = session.label,
							session_id = session.session_id,
							windows = #windows,
							blocks = #blocks,
							idle_shells = idle_shells,
						}
					end
				end
			end
		end
	end

	return {
		candidates = candidates,
		skipped = skipped,
		errors = errors,
	}
end

local function destroy_sessions(candidates)
	local destroyed = {}
	local errors = {}

	for _, candidate in ipairs(candidates) do
		local attached, attach_err = rex.call("session.attach", {
			session_id = candidate.session_id,
		})
		if attached == nil then
			errors[#errors + 1] = {
				code = "attach_failed",
				label = candidate.label,
				session_id = candidate.session_id,
				error = attach_err,
			}
		else
			local result, destroy_err = rex.call("session.destroy", {
				session_id = candidate.session_id,
				undoable_for_secs = 0,
			})
			if result == nil then
				errors[#errors + 1] = {
					code = "destroy_failed",
					label = candidate.label,
					session_id = candidate.session_id,
					error = destroy_err,
				}
			else
				destroyed[#destroyed + 1] = candidate
			end
		end
	end

	return destroyed, errors
end

local function prune_empty_sessions(ctx, args)
	local dry_run = args.dry_run
	if dry_run == nil then
		dry_run = true
	end
	local confirm = args.confirm == true
	local include_current = args.include_current == true

	if not dry_run and not confirm then
		return fail("confirmation_required", "set confirm=true to destroy empty sessions")
	end

	local discovery, discover_err = discover_prunable_sessions(ctx, include_current)
	if discovery == nil then
		return fail("list_failed", "could not list sessions", {
			error = discover_err,
		})
	end

	local destroyed = {}
	local errors = discovery.errors

	if not dry_run then
		destroyed, errors = destroy_sessions(discovery.candidates)
	end

	return {
		ok = true,
		dry_run = dry_run,
		include_current = include_current,
		candidates = discovery.candidates,
		destroyed = destroyed,
		skipped = discovery.skipped,
		errors = errors,
	}
end

local function palette_prune_empty_sessions(ctx)
	local discovery, discover_err = discover_prunable_sessions(ctx, false)
	if discovery == nil then
		return fail("list_failed", "could not list sessions", {
			error = discover_err,
		})
	end

	if #discovery.candidates == 0 then
		rex.ui.pick({
			title = "No empty sessions",
			items = {
				{ id = "none", title = "No empty sessions", icon = "check" },
			},
			confirm = "Close",
		})
		return {
			ok = true,
			dry_run = false,
			cancelled = false,
			candidates = {},
			destroyed = {},
			skipped = discovery.skipped,
			errors = discovery.errors,
		}
	end

	local items = {}
	for _, candidate in ipairs(discovery.candidates) do
		items[#items + 1] = {
			id = candidate.session_id,
			title = candidate.label,
			subtitle = candidate.blocks == 0 and "no blocks"
				or (candidate.idle_shells .. " idle shell" .. (candidate.idle_shells == 1 and "" or "s")),
			icon = "terminal",
		}
	end

	local selected, why = rex.ui.pick({
		title = "Prune Empty Sessions",
		placeholder = "Select sessions to destroy",
		multiple = true,
		confirm = "Prune selected",
		items = items,
	})
	if selected == nil then
		return {
			ok = true,
			dry_run = false,
			cancelled = true,
			reason = why,
			candidates = discovery.candidates,
			destroyed = {},
			skipped = discovery.skipped,
			errors = discovery.errors,
		}
	end

	local selected_ids = {}
	for _, id in ipairs(selected) do
		selected_ids[id] = true
	end

	local chosen = {}
	for _, candidate in ipairs(discovery.candidates) do
		if selected_ids[candidate.session_id] then
			chosen[#chosen + 1] = candidate
		end
	end

	local destroyed, destroy_errors = destroy_sessions(chosen)
	if #destroy_errors > 0 then
		local error_items = {}
		for _, err in ipairs(destroy_errors) do
			error_items[#error_items + 1] = {
				id = err.session_id or err.label or "error",
				title = err.label or err.session_id or "unknown session",
				subtitle = err.code,
				icon = "gear",
			}
		end
		rex.ui.pick({
			title = "Some sessions could not be pruned",
			items = error_items,
			confirm = "Close",
		})
	end

	return {
		ok = true,
		dry_run = false,
		cancelled = false,
		candidates = discovery.candidates,
		destroyed = destroyed,
		skipped = discovery.skipped,
		errors = destroy_errors,
	}
end

local function init_project(args)
	local warnings = {}

	if args.spec_version ~= SPEC_VERSION then
		return fail("bad_spec", "unsupported spec_version", {
			expected = SPEC_VERSION,
			got = args.spec_version,
		})
	end

	if type(args.label) ~= "string" or args.label == "" or #args.label > 128 then
		return fail("bad_spec", "label must be a non-empty string of at most 128 bytes")
	end

	if
		type(args.idempotency_key) ~= "string"
		or args.idempotency_key == ""
		or #args.idempotency_key > MAX_IDEMPOTENCY_KEY
	then
		return fail("idempotency_key_invalid", "idempotency_key must be 1-128 bytes")
	end

	if type(args.path) ~= "string" or args.path:sub(1, 1) ~= "/" then
		return fail("path_missing", "path must be an absolute path", {
			path = args.path,
		})
	end

	local path = normalize_path(args.path)
	if not is_directory(path) then
		return fail("path_missing", "project path does not exist: " .. path, {
			path = path,
		})
	end

	if args.expected_path ~= nil and type(args.expected_path) ~= "string" then
		return fail("bad_spec", "expected_path must be a string")
	end
	if args.expected_path ~= nil and normalize_path(args.expected_path) ~= path then
		warnings[#warnings + 1] = {
			code = "expected_path_mismatch",
			message = "expected_path does not match path",
			expected_path = args.expected_path,
			path = path,
		}
	end

	if args.windows ~= nil and type(args.windows) ~= "table" then
		return fail("bad_spec", "windows must be an array")
	end

	local spec = {
		path = path,
		windows = args.windows,
	}

	local expected_windows, meta, spec_err = build_windows(spec, warnings)
	if expected_windows == nil then
		return spec_err
	end

	local existing, list_err, match_count = find_session(args.label)
	if list_err ~= nil then
		return fail("create_failed", "could not list sessions", {
			stage = "session.list",
			error = list_err,
		})
	end
	if match_count > 1 then
		return fail("duplicate_label", "more than one session has this label", {
			label = args.label,
			matches = match_count,
		})
	end

	if existing ~= nil then
		local view, view_err = nil, nil
		if attach_session(existing.session_id, warnings) then
			view, view_err = session_windows(existing.session_id)
		end
		if view == nil then
			warnings[#warnings + 1] = {
				code = "inspect_failed",
				message = "could not inspect existing session",
				error = view_err,
			}
			view = { windows = {}, active_window_id = nil }
		end

		local matches, missing, extra = compare_windows(view.windows, expected_windows)
		return {
			ok = true,
			session_id = existing.session_id,
			path = path,
			created = false,
			focus_applied = false,
			active_window_id = view.active_window_id,
			windows = view.windows,
			empty = #view.windows == 0,
			matches_spec = matches,
			missing_windows = missing,
			extra_windows = extra,
			warnings = warnings,
		}
	end

	local selected_focus = focus_index(expected_windows, args.focus)
	if selected_focus == nil then
		warnings[#warnings + 1] = {
			code = "focus_invalid",
			message = "focus does not name a window; using the first window",
			focus = args.focus,
		}
		selected_focus = 1
	end

	local result, create_err = rex.call("session.create", {
		label = args.label,
		idempotency_key = args.idempotency_key,
		initial_windows = expected_windows,
	})
	if result == nil then
		return fail("create_failed", "could not create session", {
			stage = "session.create",
			label = args.label,
			error = create_err,
		})
	end

	local attached = attach_session(result.session_id, warnings)
	if attached then
		local own_result, own_err = rex.call("session.own_block", {
			session_id = result.session_id,
		})
		if own_result == nil then
			warnings[#warnings + 1] = {
				code = "own_block_failed",
				message = "could not claim the new session's blocks",
				session_id = result.session_id,
				error = own_err,
			}
		end
	end

	-- The layout API accepts block labels, but set them explicitly as well so
	-- session.view and future matches_spec checks agree with the spec.
	if attached then
		for window_index, initial in ipairs(result.initial_windows or {}) do
			local window_meta = meta[window_index] or {}
			for block_index, block_id in ipairs(initial.block_ids or {}) do
				local block = window_meta[block_index]
				if block ~= nil and block.label ~= nil then
					local label_result, label_err = rex.call("session.set_block_label", {
						session_id = result.session_id,
						block_id = block_id,
						label = block.label,
					})
					if label_result == nil then
						warnings[#warnings + 1] = {
							code = "block_label_failed",
							window = expected_windows[window_index] and expected_windows[window_index].window_label,
							block = block.label,
							message = "could not set block label",
							error = label_err,
						}
					end
				end
			end
		end
	end

	local focus_window_id = nil
	local focus_applied = false
	local initial_window = result.initial_windows and result.initial_windows[selected_focus]
	if initial_window ~= nil then
		focus_window_id = initial_window.window_id
		if attached then
			local focus_result, focus_err = rex.call("session.focus_window", {
				session_id = result.session_id,
				window_id = focus_window_id,
			})
			if focus_result == nil then
				warnings[#warnings + 1] = {
					code = "focus_failed",
					message = "could not focus the requested window",
					window_id = focus_window_id,
					error = focus_err,
				}
			else
				focus_applied = true
			end
		end
	end

	local view, view_err = nil, nil
	if attached then
		view, view_err = session_windows(result.session_id)
	end
	if view ~= nil then
		merge_block_meta(view.windows, meta)
	end
	if view == nil then
		warnings[#warnings + 1] = {
			code = "inspect_failed",
			message = "could not inspect the new session",
			error = view_err,
		}
		view = {
			active_window_id = focus_window_id,
			windows = created_windows(result, meta, expected_windows),
		}
	end

	local matches, missing, extra = compare_windows(view.windows, expected_windows)
	return {
		ok = true,
		session_id = result.session_id,
		path = path,
		created = true,
		focus_applied = focus_applied,
		active_window_id = view.active_window_id or focus_window_id,
		windows = view.windows,
		empty = #view.windows == 0,
		matches_spec = matches,
		missing_windows = missing,
		extra_windows = extra,
		warnings = warnings,
	}
end

rex.action({
	name = "tv_project_init",
	title = "TV: Initialize Project",
	category = "TV",
	description = "Create or return a Rex session from a versioned TV project spec.",
	args = {
		spec_version = "integer",
		label = "string",
		path = "string",
		expected_path = "string?",
		focus = "any?",
		windows = "array?",
		idempotency_key = "string",
	},
	run = function(_, args)
		return init_project(args)
	end,
})

rex.action({
	name = "prune_empty_sessions",
	title = "Prune Empty Sessions…",
	category = "Maintenance",
	description = "List sessions with no live work, and optionally destroy them.",
	args = {
		dry_run = "boolean?",
		confirm = "boolean?",
		include_current = "boolean?",
	},
	run = function(ctx, args)
		if ctx.origin == "palette" then
			return palette_prune_empty_sessions(ctx)
		end
		return prune_empty_sessions(ctx, args)
	end,
})
