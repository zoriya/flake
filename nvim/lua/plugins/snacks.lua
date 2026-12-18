local function git_show(ref)
	local git_root = Snacks.git.get_root()
	---@type snacks.picker.finder
	local function finder(_opts, ctx)
		return require("snacks.picker.source.proc").proc(
			ctx:opts({
				cmd = "git",
				args = { "show", "--name-status", "--pretty=tformat:", ref },
				cwd = Snacks.git.get_root(),
				transform = function(item)
					item.cwd = git_root
					item.file = string.sub(item.text, 3)
					item.commit = ref
				end,
			}),
			ctx
		)
	end

	Snacks.picker.pick({
		title = "Git show " .. ref,
		finder = finder,
		preview = "git_show",
		name = "git_show",
		confirm = function(picker, item)
			picker:close()
			vim.cmd("Gedit " .. ref .. ":" .. item.file)
		end,
		actions = {
			edit_split = function(picker, item)
				picker:close()
				vim.cmd("Gsplit " .. ref .. ":" .. item.file)
			end,
			edit_vsplit = function(picker, item)
				picker:close()
				vim.cmd("Gvsplit " .. ref .. ":" .. item.file)
			end,
		}

	})
end

return {
	{
		"snacks-nvim",
		event = "DeferredUIEnter",
		opts = {
			terminal = {},
			input = {
				enabled = true,
			},
			indent = {
				enabled = true,
				filter = function(buf)
					return vim.g.snacks_indent ~= false
						and vim.b[buf].snacks_indent ~= false
						and (vim.bo[buf].buftype == "" or vim.api.nvim_buf_get_name(buf):match("^jj://") ~= nil)
				end,
				indent = {
					char = "▏",
				},
				animate = {
					enabled = false,
				},
				scope = {
					char = "▏",
				},
				chunk = {
					char = {
						vertical = "▏",
					},
				},
			},
			zen = {
				toggles = {
					dim = false,
				},
				show = {
					statusline = true,
				},
			},
			styles = {
				input = {
					relative = "cursor",
					row = -3,
					col = 0,
					keys = {
						i_esc = { "<esc>", { "cmp_close", "cancel" }, mode = "i", expr = true },
					},
				},
				zen = {
					width = 200,
					backdrop = {
						transparent = false,
						blend = 0,
					},
				},
				terminal = {
					fixbuf = false,
					keys = {
						term_normal = false,
					},
					wo = {
						winbar = "",
					}
				}
			},
			picker = {
				main = { current = true },
				win = {
					input = {
						keys = {
							["<Esc>"] = { "close", mode = { "n", "i" } },
							["<c-c>"] = { "close", mode = { "n", "i" } },
							["<c-u>"] = { "preview_scroll_up", mode = { "i", "n" } },
							["<c-d>"] = { "preview_scroll_down", mode = { "i", "n" } },
							["<c-a>"] = { function() vim.cmd "normal! I" end, mode = { "i" } },
							["<c-e>"] = { function() vim.cmd "startinsert!" end, mode = { "i" } },
							["<c-/>"] = { "toggle_help_input", mode = { "i" } },
							["<c-?>"] = { "toggle_help_input", mode = { "i" } },
							["<c-_>"] = { "toggle_help_input", mode = { "i" } },
						},
					},
				},
				sources = {
					files = {
						hidden = true,
					},
					grep = {
						layout = "bottom",
						hidden = true,
					},
					git_branches = {
						all = true,
					},
					git_log = {
						confirm = "git_show",
						win = {
							input = {
								keys = {
									["<c-f>"] = { "git_fixup", mode = { "i", "n" } },
								},
							},
						},
					},
					git_log_file = {
						confirm = "git_show",
						win = {
							input = {
								keys = {
									["<c-f>"] = { "git_fixup", mode = { "i", "n" } },
								},
							},
						},
					},
				},
				actions = {
					git_show = function(picker, item)
						picker:close()
						git_show(item.commit)
					end,
					git_fixup = function(picker, item)
						picker:close()
						vim.cmd("G commit --fixup=" .. item.commit)
					end
				},
				layouts = {
					default = {
						layout = {
							box = 'horizontal',
							backdrop = false,
							width = 0.8,
							height = 0.9,
							border = 'none',
							{
								box = 'vertical',
								{
									win = 'input',
									title = ' {source} {live} ',
									title_pos = 'center',
									border = 'solid',
									height = 1,
								},
								{
									win = 'list',
									border = 'solid',
								},
							},
							{
								win = 'preview',
								width = 0.5,
								title = '  {preview}  ',
								title_pos = 'center',
								border = "top",
							},
						},
					},
					vertical = {
						layout = {
							backdrop = false,
							width = 0.5,
							min_width = 80,
							height = 0.8,
							min_height = 30,
							box = "vertical",
							border = "none",
							{
								win = "input",
								height = 1,
								border = "solid",
								title = " {title} {live} ",
							},
							{ win = "list", border = "solid" },
							{
								win = "preview",
								title = "{preview}",
								height = 0.4,
								border = "top"
							},
						},
					},
					ivy = {
						layout = {
							box = "horizontal",
							backdrop = false,
							width = 0,
							height = 0.5,
							border = "none",
							{
								box = "vertical",
								border = "none",
								{
									win = "input",
									title = " {title} {live} ",
									height = 1,
									border = "solid"
								},
								{ win = "list", border = "solid" },
							},
							{
								win = "preview",
								title = "  {preview}  ",
								border = "top",
								width = vim.o.columns <= 125 and 0.7 or 0.55,
							},
						},
					},
					select = {
						preview = false,
						layout = {
							backdrop = false,
							width = 0.5,
							min_width = 80,
							height = 0.4,
							min_height = 8,
							box = "vertical",
							border = "none",
							{
								win = "input",
								height = 1,
								border = "solid",
								title = " {title} ",
							},
							{ win = "list", border = "solid" },
						},
					}
				},
			},
		},
		after = function(plug)
			require("snacks").setup(plug.opts)
			require(".jj-snacks")
			Snacks.picker.git_show = git_show

			-- Let the picker open files over oil/fugitive/jj:// buffers but not over terminals (opencode/claude).
			vim.api.nvim_create_autocmd("BufWinEnter", {
				callback = function(ev)
					if vim.bo[ev.buf].buftype ~= "terminal" then
						vim.b[ev.buf].snacks_main = true
					end
				end,
			})

			vim.keymap.set("n", "<leader>zz", function() Snacks.zen() end, { desc = "Toggle zen mode" })

			vim.keymap.set("n", "<leader>f", function()
				Snacks.picker.files()
			end, { desc = "Find files" })

			vim.keymap.set("n", "<leader>F", function()
				Snacks.picker.grep()
			end, { desc = "Grep" })

			vim.keymap.set("n", "<leader>gl", function()
				Snacks.picker.git_log({ cwd = Snacks.git.get_root() })
			end, { desc = "Git log" })

			vim.keymap.set("n", "<leader>gh", function()
				Snacks.picker.git_log_file({ cwd = Snacks.git.get_root() })
			end, { desc = "Git logs buffer" })

			vim.keymap.set("n", "<leader>gB", function()
				Snacks.picker.git_branches({ cwd = Snacks.git.get_root() })
			end, { desc = "Git branches" })

			vim.keymap.set("n", "<leader>gs", function()
				Snacks.picker.git_status({ cwd = Snacks.git.get_root() })
			end, { desc = "Git status" })


			vim.keymap.set("n", "<leader>jl", Snacks.picker.jj_log, { desc = "jj log" })
			vim.keymap.set("n", "<leader>jh", Snacks.picker.jj_log_file, { desc = "jj file log" })
			vim.keymap.set("n", "<leader>js", Snacks.picker.jj_show, { desc = "jj status" })
			vim.keymap.set("n", "<leader>jS", Snacks.picker.jj_stage, { desc = "jj stage (@ / @-)" })
			vim.keymap.set("n", "<leader>jw", Snacks.picker.jj_workspaces, { desc = "jj workspaces" })
			vim.keymap.set("n", "<leader>jW", function()
				require("jj-workspaces").back()
			end, { desc = "jj previous workspace" })
			vim.keymap.set("n", "<leader>jr", function()
				Snacks.picker.jj_show({ from = "trunk()", to = "@" })
			end, { desc = "review branch" })
			vim.keymap.set("n", "<leader>jo", Snacks.picker.jj_origin, { desc = "jj changes since last push" })

			vim.keymap.set("n", "<leader>ju", function()
				local from = vim.api.nvim_buf_get_name(0)
				local cwd = vim.fs.root(vim.fs.normalize(from ~= "" and from or vim.uv.cwd() or "."), ".jj")
				-- the root workspace of a `jj workspace-init` project is a stand-in for
				-- a bare repo, so landing on it means the workspace we came from is gone
				if cwd and vim.uv.fs_stat(cwd .. "/.wsp-root") then
					cwd = cwd .. "/default"
				end
				Snacks.terminal.toggle("jjui", { cwd = cwd })
			end, { desc = "jj ui" })
		end,
	},
}
