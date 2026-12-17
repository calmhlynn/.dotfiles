-- Defaults for the local collector. No servers or screens are selected implicitly.
return {
    hosts = {},
    projects = {},
    exclude = {},
    screens = {},
    tools = {
        "nvim",
        "vim",
        "claude",
        "codex",
        "make",
        "cmake",
        "ninja",
        "cargo",
        "pytest",
        "git",
        "go",
    },
    report = {
        at = "23:58",
    },
    snapshot = {
        interval = 30,
        maximum = 1800,
        quiet = 10,
    },
}
