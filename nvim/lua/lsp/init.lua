-- Server configs live in lsp/*.lua and are discovered via 'runtimepath'.
vim.lsp.enable({ "clangd", "pyright", "vtsls" })

vim.diagnostic.config({
	virtual_text = false,
	signs = true,
	underline = true,
	update_in_insert = false,
	severity_sort = true,
})

--- Size the float against the current terminal so long hovers are not cut off.
local function lsp_float()
	return {
		border = "rounded",
		focusable = true,
		max_width = math.floor(vim.o.columns * 0.8),
		max_height = math.floor(vim.o.lines * 0.6),
		silent = false,
		wrap = true,
	}
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("lsp_float_keymaps", { clear = true }),
	callback = function(ev)
		local opts = { buffer = ev.buf }
		vim.keymap.set("n", "K", function()
			vim.lsp.buf.hover(lsp_float())
		end, vim.tbl_extend("force", opts, { desc = "LSP Hover" }))
		vim.keymap.set("n", "gK", function()
			vim.lsp.buf.signature_help(lsp_float())
		end, vim.tbl_extend("force", opts, { desc = "LSP Signature Help" }))
	end,
})

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("lsp_folding", { clear = true }),
	desc = "Prefer LSP folding over Tree-sitter where the server supports it",
	callback = function(ev)
		local client = vim.lsp.get_client_by_id(ev.data.client_id)
		if not client or not client:supports_method("textDocument/foldingRange") then
			return
		end

		for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
			vim.wo[win][0].foldexpr = "v:lua.vim.lsp.foldexpr()"
			vim.wo[win][0].foldtext = "v:lua.vim.lsp.foldtext()"
		end
	end,
})

vim.api.nvim_create_autocmd("BufWritePre", {
	group = vim.api.nvim_create_augroup("lsp_format_on_save", { clear = true }),
	desc = "Format with LSP before saving",
	callback = function(ev)
		for _, client in ipairs(vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/formatting" })) do
			-- clangd falls back to LLVM style without a .clang-format, so leave
			-- C/C++ alone unless the project declares its own style.
			if client.name ~= "clangd" or vim.fs.root(ev.buf, { ".clang-format", "_clang-format" }) then
				vim.lsp.buf.format({ bufnr = ev.buf, id = client.id, timeout_ms = 500 })
			end
		end
	end,
})
