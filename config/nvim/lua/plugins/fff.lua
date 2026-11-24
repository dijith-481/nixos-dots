local nmap_leader = Config.nmap_leader
local configured = false

-- Nixpkgs bakes an absolute store path to libfff_nvim.so into download.lua.
-- That path changes on every rebuild and stale cached bytecode keeps the old
-- one. fff also probes $CARGO_TARGET_DIR at runtime, so point it at the stable
-- symlink Home Manager maintains for the current store output.
vim.env.CARGO_TARGET_DIR = vim.fn.stdpath("cache") .. "/fff/target"

local function fff()
	Config.packadd("fff.nvim")
	if not configured then
		require("fff").setup({
			git = {
				status_text_color = true,
			},
		})
		configured = true
	end
	return require("fff")
end

nmap_leader("f", function()
	fff().find_files()
end, "Find files")
nmap_leader("/", function()
	fff().live_grep()
end, "Live grep")
