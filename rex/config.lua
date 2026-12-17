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
        -- A day with fewer typed prompts and commands is a day off, without a review.
        min_activity = 5,
    },
    snapshot = {
        interval = 30,
        maximum = 1800,
        quiet = 10,
    },
}
