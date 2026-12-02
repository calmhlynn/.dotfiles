vim.opt.completeopt = { "menu", "menuone", "noselect", "popup" }
vim.opt.complete = ".,b,f"

local completion_group = vim.api.nvim_create_augroup("lsp_completion", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
	group = completion_group,
	desc = "Enable LSP completion, auto-triggered on server trigger characters",
	callback = function(ev)
		local client = vim.lsp.get_client_by_id(ev.data.client_id)
		if not client or not client:supports_method("textDocument/completion") then
			return
		end

		vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
	end,
})

vim.keymap.set("i", "<C-Space>", function()
	return vim.fn.pumvisible() == 1 and "<C-y>" or "<C-Space>"
end, { expr = true, desc = "Confirm completion" })
