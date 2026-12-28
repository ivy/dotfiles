# herdr

[herdr](https://herdr.dev) is the primary multiplexer. Its config is [`home/dot_config/herdr/config.toml`](../home/dot_config/herdr/config.toml); keybindings are described alongside tmux's in [tmux.md](tmux.md#keybindings).

## Nerd Font glyphs

herdr has no Nerd Font setting, so glyphs reach the UI two ways:

- **Tab bar:** `ui.tab_bar_right` entries hold glyphs directly, in a command's output or a `datetime` format.
- **Agent rows:** sidebar rows accept only named tokens. The local plugin in [`home/dot_local/share/dotfiles/herdr-glyphs`](../home/dot_local/share/dotfiles/herdr-glyphs) reports a glyph-prefixed display name and state labels for each agent, at server startup and whenever herdr detects an agent. `chezmoi apply` links the plugin through `run_onchange_after_link-herdr-plugins.sh.tmpl`.

The colored state icon at the start of each row is hardcoded in herdr. `status_indicators = "symbols"` gives each state its own shape, in plain Unicode.

Glyphs are drawn by the terminal you attach from, so that machine needs the Nerd Font, not the herdr server.

To change a glyph, edit `label-agents`, apply, and run it to relabel the agents already open:

```bash
sh ~/.local/share/dotfiles/herdr-glyphs/label-agents
```

If labels are missing, `herdr plugin log list --plugin dotfiles.glyphs` shows each run and its errors.
