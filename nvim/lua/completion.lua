vim.opt.completeopt = { "menu", "menuone", "noselect", "popup" }
vim.opt.complete = ".,b,f"

local completion_group = vim.api.nvim_create_augroup("lsp_completion", { clear = true })

vim.api.nvim_create_autocmd("LspAttach", {
	group = completion_group,
	desc = "Enable LSP completion and trigger it as you type",
	callback = function(ev)
		local client = vim.lsp.get_client_by_id(ev.data.client_id)
		if not client or not client:supports_method("textDocument/completion") then
			return
		end

		vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })

		-- One trigger per buffer, not per attached client, so a second client
		-- does not register a duplicate.
		if vim.b[ev.buf].lsp_completion_trigger then
			return
		end
		vim.b[ev.buf].lsp_completion_trigger = true

		-- autotrigger only covers the server's trigger characters (`.`, `::`),
		-- so also request completion while typing an identifier.
		vim.api.nvim_create_autocmd("InsertCharPre", {
			group = completion_group,
			buffer = ev.buf,
			callback = function()
				if vim.fn.pumvisible() == 0 and vim.fn.match(vim.v.char, [[\k]]) == 0 then
					vim.schedule(vim.lsp.completion.get)
				end
			end,
		})

		-- Nvim ends complete()-driven menus on <BS>; re-request so the menu
		-- follows the shorter word instead of disappearing.
		vim.keymap.set("i", "<BS>", function()
			if vim.fn.pumvisible() == 1 then
				vim.schedule(function()
					local col = vim.api.nvim_win_get_cursor(0)[2]
					if vim.fn.match(vim.api.nvim_get_current_line():sub(1, col), [[\k$]]) >= 0 then
						vim.lsp.completion.get()
					end
				end)
			end
			return "<BS>"
		end, { buffer = ev.buf, expr = true, desc = "Backspace, keeping the completion menu" })
	end,
})

vim.keymap.set("i", "<C-Space>", function()
	if vim.fn.pumvisible() == 1 then
		-- 'noselect' leaves nothing selected; take the first item in that case.
		return vim.fn.complete_info({ "selected" }).selected == -1 and "<C-n><C-y>" or "<C-y>"
	end
	vim.schedule(vim.lsp.completion.get)
	return ""
end, { expr = true, desc = "Confirm or trigger completion" })
