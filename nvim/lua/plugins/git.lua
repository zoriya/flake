-- fugitive keybinds

vim.keymap.set("n", "<leader>gA", "<cmd>Git add -A<CR>", { desc = "Git add all" })
vim.keymap.set("n", "<leader>gc", "<cmd>Git commit<CR>", { desc = "Git commit" })
vim.keymap.set("n", "<leader>gC", "<cmd>Git commit --amend<CR>", { desc = "Git commit amend" })
vim.keymap.set("n", "<leader>gp", "<cmd>Git! push<CR>", { desc = "Git push" })
vim.keymap.set("n", "<leader>gP", "<cmd>Git! push --force-with-lease --force-if-includes<CR>",
	{ desc = "Git push force" })
vim.keymap.set("n", "<leader>gb", "<cmd>Git blame<cr>", { desc = "Git fugitive status" })
vim.keymap.set("n", "<leader>gg", vim.cmd.Git, { desc = "Git fugitive status" })

vim.api.nvim_create_user_command("Browse", function(opts)
	vim.system({ "open-url", opts.args }, { detach = true })
end, { nargs = 1, desc = "Open url with open-url" })

vim.api.nvim_create_autocmd("FileType", {
	desc = "Fix fold method",
	group = vim.api.nvim_create_augroup("git-fold-method", { clear = true }),
	callback = function(evt)
		-- this seems to trigger a bit late & we need to :e to make it work. idk why
		if evt.match == "git" then
			vim.wo.foldmethod = "syntax"
		else
			vim.wo.foldmethod = "expr"
		end
	end,
})

return {
	{
		"mini.diff",
		event = { "BufReadPost", "BufWritePost", "BufNewFile" },
		opts = {
			view = {
				style = "sign",
				signs = { add = "▕", change = "▕", delete = "▕" },
			},
			source = {
				require("jj-diff").source,
				require("mini.diff").gen_source.git(),
			},
			mappings = {
				apply = "gh",
				reset = "gH",
				textobject = "ih",
				goto_first = "[H",
				goto_prev = "[h",
				goto_next = "]h",
				goto_last = "]H",
			},
		},
		after = function(plug)
			local diff = require("mini.diff")
			diff.setup(plug.opts)
			require("jj-diff").setup()

			vim.keymap.set("n", "<leader>hr", "gHih", { remap = true, desc = "Reset Hunk" })
			vim.keymap.set("x", "<leader>hr", "gH", { remap = true, desc = "Reset Hunk" })

			vim.keymap.set("n", "<leader>hs", "ghih", { remap = true, desc = "Squash Hunk" })
			vim.keymap.set("x", "<leader>hs", "gh", { remap = true, desc = "Squash Hunk" })
			vim.keymap.set("n", "<leader>hS", function()
				local path = vim.api.nvim_buf_get_name(0)
				vim.system(
					{ "jj", "squash", "--config", require("jj-diff").editor, "--", 'file:"' .. path:gsub('[\\"]', "\\%0") .. '"' },
					{ cwd = vim.fs.dirname(path), env = { NVIM = vim.v.servername }, text = true },
					vim.schedule_wrap(function(obj)
						if obj.code ~= 0 then
							vim.notify(obj.stderr, vim.log.levels.ERROR)
						end
					end)
				)
			end, { desc = "Squash Buffer" })

			vim.keymap.set("n", "<leader>hp", function() diff.toggle_overlay(0) end, { desc = "Preview Hunk (overlay)" })
			vim.keymap.set("n", "<leader>gR", function() diff.do_hunks(0, "reset") end, { desc = "Reset Buffer" })

			vim.keymap.set("n", "<leader>hw", function()
				local opts = diff.config.options
				opts.ignore_whitespace = not opts.ignore_whitespace
				-- each buffer snapshots the config when it attaches, so re-attach them all
				for _, buf in ipairs(vim.api.nvim_list_bufs()) do
					if diff.get_buf_data(buf) ~= nil then
						diff.disable(buf)
						diff.enable(buf)
					end
				end
				vim.notify("diff: whitespace " .. (opts.ignore_whitespace and "ignored" or "counted"))
			end, { desc = "Toggle Whitespace in Diffs" })
		end,
	},

	{
		"unclash.nvim",
		-- load on enter to detect + highlight conflicts
		opts = {},
		after = function(plug)
			require("unclash").setup(plug.opts)

			local unclash = require("unclash")
			vim.keymap.set("n", "]x", unclash.next_conflict, { desc = "Next Conflict" })
			vim.keymap.set("n", "[x", unclash.prev_conflict, { desc = "Prev Conflict" })
			vim.keymap.set("n", "co", unclash.open_merge_editor, { desc = "Open Merge Editor" })
			vim.keymap.set("n", "c<", unclash.accept_current, { desc = "Accept Current" })
			vim.keymap.set("n", "c>", unclash.accept_incoming, { desc = "Accept Incoming" })
			vim.keymap.set("n", "c=", unclash.accept_both, { desc = "Accept Both" })
			vim.keymap.set("n", "<leader>x", "<cmd>UnclashQf<cr>", { desc = "Add conflicts in qf" })
		end
	},

	{
		"jj",
		event = "DeferredUIEnter",
		opts = {},
		after = function(plug)
			require("jj").setup(plug.opts)

			require("jj.utils").open_url = function(url)
				vim.system({ "open-url", url }, { detach = true })
			end

			-- jj.nvim runs jj from nvim's cwd, which might not be the file's repo (nvim in ~/work, file in ~/work/repo).
			-- Point every jj call at the file's repo, including the ones made after the remote picker returns.
			local function with_repo(root, fn)
				local runner = require("jj.core.runner")
				local execute, ui_select = runner.execute, vim.ui.select
				runner.execute = function(argv, ...)
					if argv[1] == "jj" then
						argv = { "jj", "-R", root, unpack(argv, 2) }
					end
					return execute(argv, ...)
				end
				vim.ui.select = function(items, opts, on_choice)
					return ui_select(items, opts, function(...)
						local args = table.pack(...)
						with_repo(root, function() on_choice(unpack(args, 1, args.n)) end)
					end)
				end
				local ok, err = pcall(fn)
				runner.execute, vim.ui.select = execute, ui_select
				if not ok then error(err, 0) end
			end
			vim.api.nvim_create_user_command("Jbrowse", function(cmdopts)
				local path = vim.api.nvim_buf_get_name(0)
				local root = vim.uv.fs_stat(path) and vim.fs.root(path, ".jj")
				if not root then
					return require("jj.browse").browse(cmdopts)
				end
				with_repo(root, function() require("jj.browse").browse(cmdopts) end)
			end, {
				nargs = "?",
				range = true,
				desc = "Open current file on remote (optionally pass revset; supports visual line range)",
			})

			local cmd = require("jj.cmd")
			vim.keymap.set("n", "<leader>jd", cmd.describe, { desc = "JJ describe" })
			vim.keymap.set("n", "<leader>jc", cmd.commit, { desc = "JJ commit" })
		end
	},
}
