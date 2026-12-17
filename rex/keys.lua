-- Additions to the client's default shortcuts. Rex takes ctrl+shift and alt chords;
-- plain ctrl stays with nvim, the shell and agents.
for index = 1, 9 do
    rex.bind("alt+" .. index, "client.tab.goto", { index = index })
end
rex.bind("alt+0", "client.focus_history.reverse")

-- GNOME takes the default ctrl+alt+up/down, so alt+arrow moves between panes.
-- ctrl+shift+up/down replace the default prompt jumps.
for _, direction in ipairs({ "left", "down", "up", "right" }) do
    rex.bind("alt+" .. direction, "pane.focus", { direction = direction })
    rex.bind("ctrl+shift+" .. direction, "pane.split", { direction = direction })
end

rex.bind("ctrl+shift+,", "agent_focus", { step = -1 })
rex.bind("ctrl+shift+.", "agent_focus", { step = 1 })
rex.bind("ctrl+shift+i", "client.activity")

rex.bind("ctrl+shift+a", "leaf_ask")
rex.bind("ctrl+shift+g", "leaf_review_changes")
rex.bind("ctrl+shift+o", "leaf_open")
rex.bind("ctrl+shift+l", "leaf_git")

rex.bind("ctrl+shift+j", "pane.new_floating")
rex.bind("ctrl+shift+z", "client.undo_close")

rex.mode("resize", { exclusive = true })
rex.bind("ctrl+shift+e", "client.mode.enter", { name = "resize" })
rex.bind("resize/ctrl+shift+e", "client.mode.exit")
rex.bind("resize/enter", "client.mode.exit")
rex.bind("resize/=", "pane.balance")

for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
    rex.bind("resize/" .. key, "pane.resize", { direction = direction })
    rex.bind("resize/" .. direction, "pane.resize", { direction = direction })
    rex.bind("resize/shift+" .. direction, "pane.move", { direction = direction })
end
