-- Register actions and keys only. Event handlers live in the long-running watcher.
require("actions.daily")
require("actions.agents")
require("keys")

-- >>> leaf >>>
-- Managed by `leaf rex install`; `leaf rex uninstall` removes it.
-- plugin: f20f6874e5632524
dofile("/home/skjung/.config/rex/plugins/leaf/init.lua").setup({ bin = { "/home/skjung/.local/bin/leaf" } })
-- open: idle dither extensions:ca811c1e39740985
-- <<< leaf <<<
