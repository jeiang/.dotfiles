local shell = "com.superlogical.terminal.shell"
local root = os.getenv("HOME") .. "/Projects"

rex.action({
	name = "project",
	title = "Open Project…",
	description = "Go to a project's session, or start one with pi running in it.",
	category = "Projects",
	keywords = "agent pi session",
	args = { name = "string?" },
	run = function(ctx, args)
		local list, err = rex.call("session.list")
		if not list then
			error(err, 0)
		end
		local open = {}
		for _, s in ipairs(list.sessions or {}) do
			open[s.label] = s.session_id
		end

		local name = args.name
		if not name then
			local dirs, failed = rex.exec({ "ls", "-1tp", root }, { timeout = 5 })
			if not dirs then
				error(failed, 0)
			end
			local items = {}
			for dir in dirs.stdout:gmatch("([^\n]+)/\n") do
				items[#items + 1] = { id = dir, icon = "folder", detail = open[dir] and "open" or nil }
			end
			local why
			name, why = rex.ui.pick({ title = "Open project", placeholder = "Filter projects", items = items })
			if not name then
				if why == "cancelled" then
					return
				end
				error("no answer: " .. why, 0)
			end
		end

		local id = open[name]
		if not id then
			local made, failed = rex.call("session.create", {
				label = name,
				initial_windows = {
					{
						layout = rex.layout.block({
							flavor = shell,
							options = { cwd = root .. "/" .. name, initial_input = "pi\r" },
						}),
					},
				},
			})
			if not made then
				error(failed, 0)
			end
			id = made.session_id
		end
		if ctx.client_id then
			rex.client.queue("session.select", { session_id = id })
		end
		return { session_id = id }
	end,
})

rex.bind("shift+cmd+k", "project")
