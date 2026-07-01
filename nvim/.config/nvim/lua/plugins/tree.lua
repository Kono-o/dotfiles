return {
  'nvim-neo-tree/neo-tree.nvim',
  branch = 'v3.x',
  dependencies = {
    'nvim-lua/plenary.nvim',
    'nvim-tree/nvim-web-devicons',
    'MunifTanjim/nui.nvim',
    {
      's1n7ax/nvim-window-picker',
      version = '2.*',
      config = function()
        require('window-picker').setup {
          filter_rules = {
            include_current_win = false,
            autoselect_one = true,
            bo = {
              filetype = { 'neo-tree', 'neo-tree-popup', 'notify' },
              buftype = { 'terminal', 'quickfix' },
            },
          },
        }
      end,
    },
  },
  config = function()
    require('neo-tree').setup {
      close_if_last_window = true,
      popup_border_style = 'rounded',
      enable_git_status = true,
      enable_diagnostics = true,
      open_files_do_not_replace_types = { 'terminal', 'trouble', 'qf' },
      sort_case_insensitive = false,
      sort_function = nil,
      default_component_configs = {
        container = {
          enable_character_fade = true,
        },
        indent = {
          indent_size = 2,
          padding = 1,
          with_markers = true,
          indent_marker = '│',
          last_indent_marker = '└',
          highlight = 'NeoTreeIndentMarker',
          with_expanders = nil,
          expander_collapsed = '',
          expander_expanded = '',
          expander_highlight = 'NeoTreeExpander',
        },
        icon = {
          folder_closed = '',
          folder_open = '',
          folder_empty = '󰜌',
          default = '*',
          highlight = 'NeoTreeFileIcon',
        },
        modified = {
          symbol = '[+]',
          highlight = 'NeoTreeModified',
        },
        name = {
          trailing_slash = false,
          use_git_status_colors = true,
          highlight = 'NeoTreeFileName',
        },
        git_status = {
          symbols = {
            added = '',
            modified = '',
            deleted = '✖',
            renamed = '󰁕',
            untracked = '',
            ignored = '',
            unstaged = '󰄱',
            staged = '',
            conflict = '',
          },
        },
        file_size = {
          enabled = true,
          required_width = 64,
        },
        type = {
          enabled = true,
          required_width = 122,
        },
        last_modified = {
          enabled = true,
          required_width = 88,
        },
        created = {
          enabled = true,
          required_width = 110,
        },
        symlink_target = {
          enabled = false,
        },
      },
      commands = {},
      window = {
        position = 'left',
        width = 25,
        mapping_options = {
          noremap = true,
          nowait = true,
        },
        mappings = {
          ['w'] = 'none',
          ['s'] = 'none',
          ['a'] = 'toggle_node',
          ['d'] = 'open',

          -- Cycle through sources (filesystem -> buffers -> git_status)
          ['C'] = 'next_source',                 -- cycle sources
          ['c'] = 'prev_source',                 -- cycle sources backwards

          -- Essential
          ['<space>'] = 'none',           -- open/close folders
          ['<cr>'] = 'open',                     -- open file
          ['f'] = 'add',                         -- create file (use trailing / for dir)
          ['x'] = 'delete',                      -- delete file/folder
          ['r'] = 'rename',                      -- rename file/folder
          ['?'] = 'show_help',                   -- show help
          ['<esc>'] = 'cancel',                  -- close neo-tree
          ['q'] = 'close_window',                -- close neo-tree
          ['R'] = 'refresh',                     -- refresh tree
          
          -- Additional useful mappings
          ['y'] = 'copy_to_clipboard',           -- copy file path
          ['p'] = 'paste_from_clipboard',        -- paste/move file
          ['m'] = 'move',                        -- move file (asks destination)
          ['l'] = 'open',                        -- open file (vi-style)
          ['H'] = 'toggle_hidden',               -- show/hide hidden files
          ['/'] = 'fuzzy_finder',                -- search files
          --['s'] = 'open_vsplit',                 -- open in vertical split
          --['S'] = 'open_split',                  -- open in horizontal split
        },
      },
      nesting_rules = {},
      filesystem = {
        filtered_items = {
          visible = false,
          hide_dotfiles = false,
          hide_gitignored = false,
          hide_hidden = false,
          hide_by_name = {
            '.DS_Store',
            'thumbs.db',
            'node_modules',
            '__pycache__',
            '.virtual_documents',
            '.git',
            '.python-version',
            '.venv',
          },
          hide_by_pattern = {},
          always_show = {},
          never_show = {},
          never_show_by_pattern = {},
        },
        follow_current_file = {
          enabled = false,
          leave_dirs_open = false,
        },
        group_empty_dirs = false,
        hijack_netrw_behavior = 'open_default',
        use_libuv_file_watcher = false,
        window = {
          mappings = {
          ['w'] = 'none',
          ['s'] = 'none',
          ['a'] = 'toggle_node',
          ['d'] = 'open',

          -- Cycle through sources (filesystem -> buffers -> git_status)
          ['C'] = 'next_source',                 -- cycle sources
          ['c'] = 'prev_source',                 -- cycle sources backwards

            ['<space>'] = 'none',
            ['<cr>'] = 'open',
            ['f'] = 'add',
            ['x'] = 'delete',
            ['r'] = 'rename',
            ['?'] = 'show_help',
            ['<esc>'] = 'cancel',
            ['q'] = 'close_window',
            ['R'] = 'refresh',
            ['y'] = 'copy_to_clipboard',
            ['p'] = 'paste_from_clipboard',
            ['m'] = 'move',
            ['l'] = 'open',
            ['H'] = 'toggle_hidden',
            ['/'] = 'fuzzy_finder',
            --['s'] = 'open_vsplit',
           -- ['S'] = 'open_split',
          },
          fuzzy_finder_mappings = {
            ['s'] = 'move_cursor_down',
            ['w'] = 'move_cursor_up',
          },
        },
        commands = {},
      },
        git_status = {
        window = {
          position = 'float',
          mappings = {
          ['w'] = 'none',
          ['s'] = 'none',
          ['a'] = 'none',
          ['d'] = 'none',

          -- Cycle through sources (filesystem -> buffers -> git_status)
          ['C'] = 'next_source',                 -- cycle sources
          ['c'] = 'prev_source',                 -- cycle sources backwards

            ['<space>'] = 'toggle_node',
            --['<cr>'] = 'open',
            ['?'] = 'show_help',
            ['<esc>'] = 'cancel',
            ['q'] = 'close_window',
            ['R'] = 'refresh',
            ['A'] = 'none',
            ['gA'] = 'git_add_all',
            --['u'] = 'git_unstage_file',
            --['a'] = 'git_add_file',
            --['r'] = 'git_revert_file',
            --['g'] = 'git_commit',
            --['p'] = 'git_push',
          },
        },
      },

      buffers = {
        follow_current_file = {
          enabled = true,
          leave_dirs_open = false,
        },
        group_empty_dirs = true,
        show_unloaded = true,
        window = {
          mappings = {
          ['w'] = 'none',
          ['s'] = 'none',
          ['a'] = 'none',
          ['d'] = 'none',

          -- Cycle through sources (filesystem -> buffers -> git_status)
          ['C'] = 'next_source',                 -- cycle sources
          ['c'] = 'prev_source',                 -- cycle sources backwards

            ['<space>'] = 'toggle_node',
            ['<cr>'] = 'open',
            ['x'] = 'buffer_delete',
            ['?'] = 'show_help',
            ['<esc>'] = 'cancel',
            ['q'] = 'close_window',
            ['R'] = 'refresh',
          },
        },
      },
        }

    -- Toggle neo-tree with Ctrl+T
    vim.keymap.set('n', '<leader>t', ':Neotree toggle position=left<CR>', { noremap = true, silent = true })
    vim.keymap.set('n', '<leader>gs', ':Neotree float git_status<CR>', { noremap = true, silent = true })
    -- Add w/s keymaps for neo-tree buffer only
    vim.api.nvim_create_autocmd('FileType', {
      pattern = 'neo-tree',
      callback = function()
        vim.keymap.set('n', 'w', 'k', { buffer = true, noremap = true, silent = true })
        vim.keymap.set('n', 's', 'j', { buffer = true, noremap = true, silent = true })
      end,
    })
  end,
}
