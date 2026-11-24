local opt = vim.opt
local g = vim.g
local bigfile_size = 1.5 * 1024 * 1024

local function mark_bigfile(bufnr)
	vim.b[bufnr].bigfile = true
	vim.b[bufnr].completion = false
	vim.b[bufnr].minianimate_disable = true
	vim.b[bufnr].minihipatterns_disable = true
	vim.bo[bufnr].filetype = "bigfile"
end

-- Set the filetype before the built-in extension matcher sees a CLI-opened
-- file. The FileType event then reaches the lazy LSP/Tree-sitter guards with
-- the bigfile marker already set.
vim.api.nvim_create_autocmd("BufReadPre", {
	group = vim.api.nvim_create_augroup("early_bigfile_guard", { clear = true }),
	callback = function(event)
		local path = vim.api.nvim_buf_get_name(event.buf)
		if path ~= "" and vim.fn.getfsize(path) > bigfile_size then
			mark_bigfile(event.buf)
		end
	end,
})
vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("early_bigfile_filetype", { clear = true }),
	pattern = "*",
	callback = function(event)
		if vim.b[event.buf].bigfile and event.match ~= "bigfile" then
			vim.bo[event.buf].filetype = "bigfile"
		end
	end,
})

-- Filetype detection runs after init.lua has been sourced, so registering
-- this here also covers files passed on Neovim's command line. Snacks' own
-- bigfile module is loaded after UIEnter and otherwise misses that first file.
vim.filetype.add({
	pattern = {
		[".*"] = {
			function(path, bufnr)
				if not path or not bufnr or vim.bo[bufnr].filetype == "bigfile" then
					return
				end
				if path ~= vim.fs.normalize(vim.api.nvim_buf_get_name(bufnr)) then
					return
				end

				local size = vim.fn.getfsize(path)
				if size <= 0 then
					return
				end

				local lines = vim.api.nvim_buf_line_count(bufnr)
				if size > bigfile_size or (lines > 0 and (size - lines) / lines > 1000) then
					mark_bigfile(bufnr)
					return "bigfile"
				end
			end,
		},
	},
})

-- vim.loader validates cached bytecode using (file size, mtime), but Nix store
-- files are immutable with a constant mtime. Repointing a plugin symlink during
-- a rebuild therefore cannot invalidate the cache, which can leave stale Lua
-- with GC'd store paths baked in. Scope the cache directory to the resolved
-- store paths instead: a rebuild naturally produces a new directory, so stale
-- bytecode is never reused.
local loader = vim.loader
if loader then
	local pack_dir = vim.fn.stdpath("data") .. "/site/pack/hm/opt"
	local generation = { vim.uv.fs_realpath(vim.fn.stdpath("config") .. "/init.lua") or "" }
	for _, plugin_dir in ipairs(vim.fn.glob(pack_dir .. "/*", true, true)) do
		generation[#generation + 1] = vim.uv.fs_realpath(plugin_dir) or plugin_dir
	end
	loader.path = vim.fn.stdpath("cache")
		.. "/luac-" .. vim.fn.sha256(table.concat(generation, "\n")):sub(1, 16)
	-- NVIM 0.12 enables vim.loader by default, so enable() is a no-op and won't
	-- create the directory for a path changed after startup.
	vim.fn.mkdir(loader.path, "p")
	loader.enable()
end

-- Global / Provider Settings
g.have_nerd_font = true -- Icons support
g.mapleader = " " -- Space as leader
g.maplocalleader = " " -- Local leader space

-- UI
opt.number = true -- Show line numbers
-- opt.colorcolumn = "+1" -- Draw column on the right of maximum width
opt.linebreak = true -- Wrap lines at 'breakat' (if 'wrap' is set)
-- opt.relativenumber = false -- Relative line jumps
opt.cursorline = true -- Highlight current line
opt.termguicolors = true -- True color support
opt.laststatus = 3 -- Global statusline
opt.signcolumn = "yes" -- Constant sign column
opt.list = true -- Show helpful text indicators
opt.pumborder = "single" -- Use border in popup menu
opt.pumheight = 10 -- Make popup menu smaller
opt.pummaxwidth = 100 -- Make popup menu not too wide
opt.ruler = false -- Don't show cursor coordinates
opt.shortmess = "CFOSWaco" -- Disable some built-in completion messages
opt.showmode = false -- Don't show mode in command line
opt.splitkeep = "screen" -- Reduce scroll during window split
opt.winborder = "single" -- Use border in floating windows

-- Search Behavior
opt.hlsearch = true -- Highlight search results
opt.incsearch = true -- Show search matches
opt.ignorecase = true -- Case insensitive search
opt.smartcase = true -- Smart case search
opt.inccommand = "split" -- Live substitution preview
opt.cursorlineopt = "screenline,number"

-- Indentation & Formatting
opt.expandtab = true -- Convert tabs to spaces
opt.formatoptions = "rqnl1j" -- Improve comment editing
opt.virtualedit = "block" -- Allow going past end of line in blockwise mode
opt.iskeyword = "@,48-57,_,192-255,-" -- Treat dash as `word` textobject part

-- Pattern for a start of numbered list (used in `gw`). This reads as
-- "Start of list item is: at least one special character (digit, -, +, *)
-- possibly followed by punctuation (. or `)`) followed by at least one space".
opt.formatlistpat = [[^\s*[0-9\-\+\*]\+[\.\)]*\s\+]]
opt.shiftwidth = 2 -- Indent size (2)
opt.tabstop = 2 -- Tab size (2)
opt.smartindent = true -- Auto-indent logic
opt.breakindent = true -- Wrapped line indent
opt.copyindent = true -- Maintain indent style
opt.spelloptions = "camel" -- Treat camelCase word parts as separate words

-- Performance & System
opt.updatetime = 250 -- Faster UI updates
opt.timeoutlen = 300 -- Keybind timeout delay
opt.undofile = true -- Persistent undo history
opt.swapfile = false -- Disable swap files
opt.shada = "'100,<50,s10,:1000,/100,@100,h" -- Optimized history storage
opt.synmaxcol = 500 -- Avoid pathological regex highlighting on generated/minified lines

-- Navigation & Splits
opt.scrolloff = 7 -- Context lines visible
opt.smoothscroll = true -- Pixel-level scrolling
opt.splitbelow = true -- New split bottom
opt.splitright = true -- New split right
opt.mouse = "a" -- Enable mouse support

-- Code Folding
opt.foldcolumn = "1" -- Fold indicator column
opt.foldlevel = 99 -- Default unfolded view
opt.foldlevelstart = 99 -- Start fully unfolded
-- Start cheap. Tree-sitter/LSP switches code buffers to expr folds after a
-- parser/server is actually available, avoiding fold evaluation during boot.
opt.foldmethod = "manual"
opt.foldtext = "v:lua.custom_foldtext()"
opt.foldopen:remove({ "search" })
opt.fillchars = {
	fold = " ",
	foldopen = "",
	foldsep = " ",
	foldclose = "",
}

-- Enable all filetype plugins and syntax (if not enabled, for better startup)
vim.cmd("filetype plugin indent on")
if vim.fn.exists("syntax_on") ~= 1 then
	vim.cmd("syntax enable")
end

opt.conceallevel = 2
