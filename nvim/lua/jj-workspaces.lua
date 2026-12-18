-- One nvim server per jj workspace. Changing workspace moves the UI to that
-- workspace's server (spawning it on first visit) with `:connect`, so the one
-- we left keeps its buffers, LSPs and state for when we come back.
local M = {}

local socks = vim.fn.stdpath("run") .. "/nvim-ws"
vim.fn.mkdir(socks, "p")
local function sock_of(root)
	return socks .. "/" .. vim.fn.sha256(root):sub(1, 16) .. ".sock"
end

-- where the UI goes when our workspace gets dropped under it, jj cannot tell
-- once it is gone
local default
if vim.fs.root(vim.uv.cwd(), ".jj") then
	-- fails when the workspace already has its server
	pcall(vim.fn.serverstart, sock_of(vim.fs.root(vim.uv.cwd(), ".jj")))
	vim.system({ "jj", "--ignore-working-copy", "workspace", "root", "--name", "default" }, { text = true }, function(out)
		default = out.code == 0 and vim.trim(out.stdout) or nil
	end)
end

-- the TUI hopping between our servers: our parent when it embeds us, handed
-- down to the servers we spawn
local tui = tonumber(vim.env.NVIM_WS_TUI or "") or vim.uv.os_getppid()

-- the workspace the TUI left last, shared by all its servers for M.back
local last = socks .. "/" .. tui .. ".last"

-- once the TUI left us, stay around for it to come back until it quits or our
-- workspace (so our cwd) gets dropped. A dropped workspace sends the UI to
-- default first, we go on the next tick once it left.
vim.uv.new_timer():start(2000, 2000, vim.schedule_wrap(function()
	if not vim.uv.kill(tui, 0) or (#vim.api.nvim_list_uis() == 0 and not vim.uv.cwd()) then
		vim.cmd("qall!")
	elseif not vim.uv.cwd() and default then
		local dir = default
		default = nil
		M.switch(dir)
	end
end))

local function attach(root, dir)
	local sock = sock_of(root)
	-- otherwise :connect stops the server we leave
	vim.cmd("silent detach!")
	local function connect()
		return pcall(vim.cmd, "connect " .. vim.fn.fnameescape(sock))
	end
	if connect() then
		return
	end

	-- progpath is the bare binary, our config comes from the `-u` nix wraps it with
	local cmd = { vim.v.progpath }
	for i, arg in ipairs(vim.v.argv) do
		if arg == "-u" then
			vim.list_extend(cmd, { "-u", vim.v.argv[i + 1] })
		end
	end
	vim.list_extend(cmd, { "--headless", "--listen", sock })
	-- no pipes: it outlives us, and would die writing to them once we are gone
	vim.system(cmd, {
		cwd = dir,
		detach = true,
		stdout = false,
		stderr = false,
		env = { NVIM_WS_TUI = tostring(tui) }
	})
	if not vim.wait(5000, connect, 20) then
		vim.notify("cannot start nvim for " .. root, vim.log.levels.ERROR)
	end
end

-- move the UI to the server of the workspace holding `dir`
function M.switch(dir)
	local root = vim.fs.root(dir, ".jj")
	-- our cwd is gone when our workspace got dropped, anywhere is better then
	local cwd = vim.uv.cwd()
	if root and cwd and root == vim.fs.root(cwd, ".jj") then
		return
	end
	local out = vim.system(
		{ "jj", "--ignore-working-copy", "workspace", "list", "-T", 'root ++ "\n"' },
		{ cwd = cwd or dir, text = true }
	):wait()
	if not root or not vim.list_contains(vim.split(out.stdout or "", "\n"), root) then
		vim.notify(dir .. " is not a workspace of this repo", vim.log.levels.ERROR)
	elseif #vim.api.nvim_list_uis() > 0 then
		-- a server nobody looks at (a shell in its terminal) has no UI to move
		local from = cwd and vim.fs.root(cwd, ".jj")
		if from then
			vim.fn.writefile({ from }, last)
		end
		attach(root, dir)
	end
end

-- go back to the workspace we were on before this one
function M.back()
	local dir = vim.uv.fs_stat(last) and vim.fn.readfile(last)[1]
	-- a dropped workspace would resolve to the repo above it
	if not dir or vim.fn.isdirectory(dir) == 0 then
		vim.notify("no previous workspace", vim.log.levels.WARN)
		return
	end
	M.switch(dir)
end

return M
