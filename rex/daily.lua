-- Script entry point. Keep rex.on and long-running work out of init.lua.
local args = rex.args
local mode = args.mode or "digest"

if mode == "watch" then
    require("scripts.watcher").start(args)
elseif mode == "monitor" then
    require("scripts.monitor").run(args)
elseif mode == "digest" or mode == "timeline" or mode == "failures" or mode == "inspect" then
    return require("lib.query").run(mode, args)
else
    error("Unknown daily mode: " .. tostring(mode))
end
