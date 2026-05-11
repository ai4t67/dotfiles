return {
  {
    "3rd/diagram.nvim",
    dependencies = { "3rd/image.nvim" },
    ft = { "markdown", "codecompanion", "Avante" },
    opts = function()
      return {
        integrations = {
          require("diagram.integrations.markdown"),
        },
        -- Disable auto-render. By default diagram.nvim re-renders the entire
        -- buffer on InsertLeave / BufWinEnter / TextChanged — which spawns
        -- `mmdc` (and chromium) repeatedly while you type. We want compute
        -- only when explicitly requested via the hover keybind below.
        events = {
          render_buffer = {},
          clear_buffer = { "BufLeave" },
        },
        renderer_options = {
          mermaid = {
            theme = "forest",
            background = nil,
            scale = 4,            -- 4× density → sharper hover-tab render
            width = 1600,         -- give mmdc more pixels to work with
            height = 1200,
          },
        },
      }
    end,
    keys = {
      -- Render the mermaid block under the cursor in a new tab at full size.
      -- This is the diagram.nvim built-in hover API; it's lazy by definition.
      { "<leader>md", function() require("diagram").show_diagram_hover() end, desc = "Mermaid: render diagram under cursor" },
      -- Force a full-buffer render (rarely needed since auto-render is off).
      { "<leader>mD", function() require("diagram").render() end, desc = "Mermaid: render all diagrams in buffer" },
      -- Clear all rendered images for the current buffer.
      { "<leader>mc", function() require("diagram").clear() end, desc = "Mermaid: clear rendered diagrams" },
    },
    config = function(_, opts)
      -- mmdc runs mermaid through Puppeteer; point it at system chromium so it
      -- doesn't try to download its own Chrome to ~/.cache/puppeteer.
      if vim.fn.executable("chromium") == 1 then
        vim.env.PUPPETEER_EXECUTABLE_PATH = vim.fn.exepath("chromium")
      end

      require("diagram").setup(opts)

      -- ── Kitty graphics cleanup ─────────────────────────────────────────────
      -- With kitty_method = "normal", every render uploads an image and places
      -- it via cursor coords; the image lives in Kitty's memory until something
      -- explicitly deletes it. image.nvim's :clear() sends the per-image delete
      -- but in practice — especially through tmux passthrough during a redraw —
      -- the sequence can be dropped, leaving a "ghost" image that re-renders on
      -- every tmux pane/window switch. The only way to fully kill it is the
      -- raw Kitty "delete all images" sequence:  ESC _Ga=d ESC \
      -- Inside tmux this must be wrapped in DCS passthrough (\ePtmux;<escaped>\e\\),
      -- with every inner ESC doubled.
      local function flush_kitty_graphics()
        local raw = "\27_Ga=d\27\\"
        if vim.env.TMUX then
          raw = "\27Ptmux;\27\27_Ga=d\27\27\\\27\\"
        end
        io.stdout:write(raw)
        io.stdout:flush()
      end

      local function full_flush()
        pcall(function() require("image").clear() end)
        flush_kitty_graphics()
        pcall(function() vim.cmd.redraw({ bang = true }) end)
      end

      -- Manual recovery: <leader>mf or :MermaidFlush — for when a ghost slips
      -- through anyway. Cheaper than detaching tmux.
      vim.api.nvim_create_user_command("MermaidFlush", full_flush,
        { desc = "Force-clear all rendered images from Kitty + image.nvim state" })
      vim.keymap.set("n", "<leader>mf", full_flush, { desc = "Mermaid: flush ghost images" })

      -- Expose for the close handler below.
      _G.__diagram_full_flush = full_flush

      -- ── Workaround for diagram.nvim hover.lua bug ──────────────────────────
      -- Upstream creates a 5-line header in the new tab and then anchors the
      -- image at y = 5, which makes image.nvim call screenpos() for line 6 —
      -- E966 Invalid line number. Replace show_diagram_hover with a version
      -- that pre-pads the buffer with enough blank lines for the image to
      -- anchor cleanly.
      --
      -- IMPORTANT: init.lua loads the hover module as require("diagram/hover")
      -- (slash form). Lua caches require results by the exact string, so the
      -- dot form would load a second, separate copy and our override would
      -- modify the wrong table. Match the slash form.
      local hover_mod = require("diagram/hover")
      local image_nvim = require("image")

      hover_mod.show_diagram_hover = function(diagram, integrations, renderer_options)
        local bufnr = vim.api.nvim_get_current_buf()
        local ft = vim.bo[bufnr].filetype

        local integration
        for _, i in ipairs(integrations) do
          if vim.tbl_contains(i.filetypes, ft) then integration = i; break end
        end
        if not integration then return end

        local renderer
        for _, r in ipairs(integration.renderers) do
          if r.id == diagram.renderer_id then renderer = r; break end
        end
        if not renderer then
          vim.notify("No renderer for " .. diagram.renderer_id, vim.log.levels.ERROR)
          return
        end

        local renderer_result = renderer.render(diagram.source, renderer_options[renderer.id] or {})
        if not renderer_result then return end

        local function show_in_tab()
          if vim.fn.filereadable(renderer_result.file_path) == 0 then
            vim.notify("Diagram file not found: " .. renderer_result.file_path, vim.log.levels.ERROR)
            return
          end
          vim.notify("✓ Diagram ready", vim.log.levels.INFO, { replace = true, timeout = 1000 })

          vim.cmd("tabnew")
          local buf = vim.api.nvim_get_current_buf()
          local win = vim.api.nvim_get_current_win()

          vim.api.nvim_buf_set_name(buf, diagram.renderer_id .. " diagram")
          vim.bo[buf].buftype = "nofile"
          vim.bo[buf].bufhidden = "wipe"
          vim.bo[buf].swapfile = false

          local header = {
            "# " .. diagram.renderer_id:upper() .. " Diagram",
            "",
            "Press 'q' to close · 'o' to open in system viewer",
            "",
            "",
          }
          -- Pad with blank lines so image.nvim has somewhere to anchor and
          -- enough virtual-line space to render. Generous on purpose — extra
          -- padding is invisible (you only see the image and the header).
          for _ = 1, 200 do table.insert(header, "") end
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, header)

          local image = image_nvim.from_file(renderer_result.file_path, {
            buffer = buf,
            window = win,
            with_virtual_padding = true,
            inline = true,
            x = 0,
            y = 5,
          })

          if image then
            image:render()
          else
            vim.api.nvim_buf_set_lines(buf, -1, -1, false, {
              "Image display failed: " .. renderer_result.file_path,
            })
          end

          local close = function()
            -- Sequence matters: clear image.nvim's tracking first (so it stops
            -- believing the image is visible), then close the tab, then flush
            -- kitty memory. The redraw after kicks Kitty to repaint the
            -- now-clean screen state.
            if image then pcall(function() image:clear() end) end
            pcall(function() require("image").clear() end)
            vim.cmd("tabclose")
            _G.__diagram_full_flush()
          end
          vim.keymap.set("n", "q", close, { buffer = buf, desc = "Close diagram tab" })
          vim.keymap.set("n", "<Esc>", close, { buffer = buf, desc = "Close diagram tab" })
          vim.keymap.set("n", "o", function() vim.ui.open(renderer_result.file_path) end,
            { buffer = buf, desc = "Open with system viewer" })
        end

        if renderer_result.job_id then
          local timer = vim.loop.new_timer()
          if not timer then return end
          timer:start(0, 100, vim.schedule_wrap(function()
            if vim.fn.jobwait({ renderer_result.job_id }, 0)[1] ~= -1 then
              if timer:is_active() then timer:stop() end
              if not timer:is_closing() then timer:close(); show_in_tab() end
            end
          end))
        else
          show_in_tab()
        end
      end
    end,
  },
}
