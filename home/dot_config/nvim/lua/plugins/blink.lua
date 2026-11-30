return {
  "saghen/blink.cmp",
  version = false,
  dependencies = { "saghen/blink.lib" },
  build = function()
    require("blink.cmp").build():pwait()
  end,
}
