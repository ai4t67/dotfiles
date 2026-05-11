return {
  {
    "3rd/image.nvim",
    -- Load early so the hijack autocommand is registered before BufRead
    -- fires when nvim opens an image file from the command line.
    -- Both image hijack and markdown integration need this.
    event = { "BufReadPre *.png", "BufReadPre *.jpg", "BufReadPre *.jpeg", "BufReadPre *.gif", "BufReadPre *.webp", "BufReadPre *.avif", "BufReadPre *.md", "BufReadPre *.markdown" },
    opts = {
      backend = "kitty",
      processor = "magick_cli",
      integrations = {
        markdown = {
          enabled = true,
          clear_in_insert_mode = true,            -- clear when editing, less churn
          download_remote_images = true,
          only_render_image_at_cursor = true,     -- HUGE win on SSH: render one image at a time
          floating_windows = false,
          filetypes = { "markdown", "vimwiki" },
        },
        neorg = { enabled = false },
        html = { enabled = false },
        css = { enabled = false },
      },
      max_width = 400,                            -- absolute cell cap; effectively disabled — window % wins first
      max_height = 200,                           -- ditto. raised from 10 → 80 → 200 to stop being the bottleneck
                                                  -- on a slow SSH link, drop these back to ~80 / 12
      max_width_window_percentage = 100,          -- use full window width
      max_height_window_percentage = 100,         -- use full window height (we render in a fresh tab — no other content)
      window_overlap_clear_enabled = true,
      window_overlap_clear_ft_ignore = { "cmp_menu", "cmp_docs", "" },
      editor_only_render_when_focused = true,     -- don't ship images to unfocused nvim
      tmux_show_only_in_active_window = true,
      kitty_method = "normal",                    -- was "unicode-placeholders": that mode anchors each image row
                                                  -- on its own virt_line, and any line-height mismatch shows as
                                                  -- horizontal seams. tmux 3.5+ with allow-passthrough on
                                                  -- supports the standard APC method cleanly, no need to fall back.
      hijack_file_patterns = { "*.png", "*.jpg", "*.jpeg", "*.gif", "*.webp", "*.avif" },
    },
    config = function(_, opts)
      local image = require("image")
      image.setup(opts)

      -- :ImageToggle  →  flip rendering on/off without restarting nvim
      vim.api.nvim_create_user_command("ImageToggle", function()
        if image.is_enabled() then
          image.disable()
          vim.notify("image.nvim: OFF", vim.log.levels.INFO)
        else
          image.enable()
          vim.notify("image.nvim: ON", vim.log.levels.INFO)
        end
      end, { desc = "Toggle image.nvim rendering" })

      -- <leader>ti  →  same toggle, keybind form
      vim.keymap.set("n", "<leader>ti", "<cmd>ImageToggle<cr>", { desc = "Toggle images" })
    end,
  },
}
