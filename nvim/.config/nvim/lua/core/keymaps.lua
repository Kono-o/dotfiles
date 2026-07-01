--Set leader key
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- Disable the spacebar key's default behavior in Normal and Visual modes
vim.keymap.set({ "n", "v" }, "<Space>", "<Nop>", { silent = true })
vim.keymap.set({ "n", "v", "x" }, "w", "<Nop>", { noremap = true, silent = true })
vim.keymap.set({ "n", "v", "x" }, "a", "<Nop>", { noremap = true, silent = true })
vim.keymap.set({ "n", "v", "x" }, "s", "<Nop>", { noremap = true, silent = true })
vim.keymap.set({ "n", "v", "x" }, "d", "<Nop>", { noremap = true, silent = true })

vim.keymap.set({ "n", "v", "x" }, "a", "h", opts) -- left
vim.keymap.set({ "n", "v", "x" }, "s", "j", opts) -- down
vim.keymap.set({ "n", "v", "x" }, "w", "k", opts) -- up
vim.keymap.set({ "n", "v", "x" }, "d", "l", opts) -- right

-- WORD MOVEMENT - Forward and Backward
vim.keymap.set("n", "<C-w>", "w", opts) -- Next word
vim.keymap.set("n", "<C-b>", "b", opts) -- Previous word
vim.keymap.set("v", "<C-w>", "w", opts)
vim.keymap.set("v", "<C-b>", "b", opts)
vim.keymap.set("i", "<C-w>", "<C-o>w", opts)
vim.keymap.set("i", "<C-b>", "<C-o>b", opts)

-- For conciseness
local opts = { noremap = true, silent = true }

-- SAVE FILE (all modes)
vim.keymap.set("n", "<C-s>", "<cmd>wa<CR>", opts) -- Save all buffers in normal mode
vim.keymap.set("i", "<C-s>", "<Esc><cmd>wa<CR>a", opts) -- Save all, stay in insert mode
vim.keymap.set("v", "<C-s>", "<Esc><cmd>wa<CR>gv", opts) -- Save all, restore selection

--QUIT FILE
vim.keymap.set("n", "<C-q>", "<cmd> qa <CR>", opts) --quit all
vim.keymap.set("n", "<leader>q", "<cmd> q <CR>", opts) --quit window
vim.keymap.set("n", "<C-S-q>", "<cmd> qa! <CR>", opts) --force quit
vim.keymap.set("i", "<C-q>", "<cmd> qa <CR>", opts) --quit all
vim.keymap.set("i", "<leader>q", "<cmd> q <CR>", opts) --quit window
vim.keymap.set("i", "<C-S-q>", "<cmd> qa! <CR>", opts) --force quit

-- SELECT ALL
vim.keymap.set("n", "<C-a>", "ggVG", opts) -- Select all in normal mode
vim.keymap.set("i", "<C-a>", "<Esc>ggVG", opts) -- Select all in insert mode
vim.keymap.set("v", "<C-a>", "<Esc>ggVG", opts) -- Select all in visual mode

--UNDO REDO
vim.keymap.set("n", "<C-z>", "u", opts)
vim.keymap.set("n", "<C-S-z>", "<C-r>", opts)

vim.keymap.set("i", "<C-z>", "<C-o>u", opts)
vim.keymap.set("i", "<C-S-z>", "<C-o><C-r>", opts)

-- COPY - Enter visual mode to select, then copy
vim.keymap.set("n", "<C-c>", 'viw"+y', opts) -- Select word under cursor and copy
vim.keymap.set("v", "<C-c>", '"+y', opts) -- Copy selection
vim.keymap.set("i", "<C-c>", '<Esc>viw"+ya', opts) -- Select word under cursor, copy, back to insert

-- PASTE
vim.keymap.set("n", "<C-v>", '"+p', opts) -- Paste in normal mode
vim.keymap.set("v", "<C-v>", '"_d"+P', opts) -- Paste over selection
vim.keymap.set("i", "<C-v>", "<C-r>+", opts) -- Paste in insert mode

-- delete single character without copying into register
vim.keymap.set("n", "x", '"_x', opts)

-- Vertical scroll and center
vim.keymap.set("n", "<C-d>", "<C-d>zz", opts)
vim.keymap.set("n", "<C-u>", "<C-u>zz", opts)
vim.keymap.set("i", "<C-d>", "<C-d>zz", opts)
vim.keymap.set("i", "<C-u>", "<C-u>zz", opts)

-- Find and center
vim.keymap.set("n", "n", "nzzzv", opts)
vim.keymap.set("n", "N", "Nzzzv", opts)

-- Resize with arrows
--vim.keymap.set('n', '<leader>Up', ':resize -2<CR>', opts)
--vim.keymap.set('n', '<leader>Down', ':resize +2<CR>', opts)
--vim.keymap.set('n', '<leader>Left', ':vertical resize -2<CR>', opts)
--vim.keymap.set('n', '<leader>Right', ':vertical resize +2<CR>', opts)

-- Buffers
-- vim.keymap.set('n', '<Tab>', ':bnext<CR>', opts)
-- vim.keymap.set('n', '<S-Tab>', ':bprevious<CR>', opts)
-- vim.keymap.set('n', '<leader>x', ':bdelete!<CR>', opts) -- close buffer
-- vim.keymap.set('n', '<leader>b', '<cmd> enew <CR>', opts) -- new buffer

-- Window management
vim.keymap.set("n", "<leader>v", "<C-w>v", opts) -- split window vertically
vim.keymap.set("n", "<leader>h", "<C-w>s", opts) -- split window horizontally
vim.keymap.set("n", "<leader>we", "<C-w>=", opts) -- make split windows equal width & height
vim.keymap.set("n", "<leader>x", ":close<CR>", opts) -- close current split window

-- Navigate between splits
vim.keymap.set("n", "<leader>w", ":wincmd k<CR>", opts)
vim.keymap.set("n", "<leader>s", ":wincmd j<CR>", opts)
vim.keymap.set("n", "<leader>a", ":wincmd h<CR>", opts)
vim.keymap.set("n", "<leader>d", ":wincmd l<CR>", opts)

-- Tabs
-- vim.keymap.set('n', '<leader>to', ':tabnew<CR>', opts) -- open new tab
-- vim.keymap.set('n', '<leader>tx', ':tabclose<CR>', opts) -- close current tab
-- vim.keymap.set('n', '<leader>tn', ':tabn<CR>', opts) --  go to next tab
-- vim.keymap.set('n', '<leader>tp', ':tabp<CR>', opts) --  go to previous tab

-- Toggle line wrapping
vim.keymap.set("n", "<leader>lw", "<cmd>set wrap!<CR>", opts)

-- Stay in indent mode
vim.keymap.set("v", "<", "<gv", opts)
vim.keymap.set("v", ">", ">gv", opts)

-- Keep last yanked when pasting
vim.keymap.set("v", "p", '"_dP', opts)

-- Diagnostic keymaps
vim.keymap.set("n", "[d", function()
	vim.diagnostic.jump({ count = -1, float = true })
end, { desc = "Go to previous diagnostic message" })

vim.keymap.set("n", "]d", function()
	vim.diagnostic.jump({ count = 1, float = true })
end, { desc = "Go to next diagnostic message" })

vim.keymap.set("n", "<leader>dd", vim.diagnostic.open_float, { desc = "Open floating diagnostic message" })
vim.keymap.set("n", "<leader>dl", vim.diagnostic.setloclist, { desc = "Open diagnostics list" })
