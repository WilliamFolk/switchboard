# Switchboard

A Windows launcher for [Claude Code](https://claude.com/claude-code) running inside WSL.
Pick a Claude account, pick a project, then open it in VS Code — either as the project
itself, or as a separate **agent** on its own git branch and worktree, so several Claude
sessions can work on the same project in parallel. When an agent is done, Claude merges
its work back for you.

## Requirements

On Windows:

- WSL 2 with an Ubuntu distribution
- VS Code with the **WSL** extension (`ms-vscode-remote.remote-wsl`)

Inside Ubuntu (WSL):

- Claude Code (`claude`) — installed *inside* WSL; a Windows install does not count
- `git`, with your name and email set
- `jq`

And a Claude account to sign in with.

Optional: the **Claude Code** extension in VS Code, for the marks that show which projects
are open in VS Code, and Claude Code installed on Windows too, for
[`P`](#claude-on-windows-p).

## Setup from scratch

1. **Install WSL and Ubuntu.** In PowerShell opened as administrator:

   ```powershell
   wsl --install -d Ubuntu
   ```

   Restart if asked, then open **Ubuntu** from the Start menu once and create your Linux user.

2. **Install the tools inside Ubuntu:**

   ```bash
   sudo apt update && sudo apt install -y git jq
   curl -fsSL https://claude.ai/install.sh | bash
   git config --global user.name "Your Name"
   git config --global user.email you@example.com
   ```

   Open a new Ubuntu window afterwards and check that `claude --version` works.

3. **Install VS Code** on Windows and add the **WSL** extension. In a new Ubuntu window,
   `code .` should open VS Code connected to WSL.

4. **Get Switchboard** — clone this repository, or download it as a ZIP and unpack it,
   anywhere you like (for example `C:\Tools\switchboard`).

5. **Run `Setup-Switchboard.bat`.** It checks everything listed under Requirements, lets
   you pick the Ubuntu distribution and the folder that holds your projects, can import a
   [shared setup](#shared-setup-for-every-account) brought from another PC, and creates a
   `Switchboard` shortcut (optionally on the Desktop too). Your choices are saved in
   `switchboard.local.json`, which stays on your PC and is not part of the repository.

6. **Start Switchboard** from the shortcut. The first time, the `Default` account shows
   *not signed in* — select it and finish the login in your browser. Press `H` on the
   accounts or projects screen for a short guide.

## Start screen: open and recent projects

When something is open, or was opened before, Switchboard starts on a list of it:
first what is open now (in green, with the account using it), then the last five
projects opened. A digit opens one again the same way, with the same account; one that
is already open in VS Code just comes to the front. Enter or `A` goes on to the accounts, and
`B` there comes back. The Projects screen and each project's menu mark what is open too.

Nothing new is saved for this. The history is the VS Code workspace files Switchboard
already writes to `~/.claude-launcher/workspaces/` on every open. "Open" is worked out
each time from the Claude processes running in WSL and from the Claude Code extension in
each VS Code window, which tells Claude which folders that window has open. So marks for
VS Code windows need that extension, but not any particular VS Code language, edition or
window title.

## Projects and agents

Every folder directly inside your projects folder is a project. To start a new one, press
`N` on the projects screen: it creates a git repository with a first commit, ready for
agents. To work on an existing repository, clone it into the projects folder.

Agents need a git repository with at least one commit. In a folder without git, Switchboard
offers only *Open the project itself*.

## Claude on Windows (`P`)

`P` on the projects screen runs Claude Code installed on Windows, in the Switchboard window
and your Windows home folder, on the account you picked. The account itself stays in WSL,
so sign-in, settings and history are the same as in WSL. What in it is written for Linux is
adapted for that session only, and nothing in the account changes:

- MCP servers that need Linux (stdio servers, and servers with a `headersHelper`) keep
  running in WSL through `wsl.exe`, in the environment a WSL session gives them.
- Skills that are symlinks, as the [shared setup](#shared-setup-for-every-account) makes
  them, are copied in, since Windows cannot follow a link inside WSL.
- Settings `env` variables that hold a Linux path get a Windows value: the one Windows
  has, the Azure CLI's Windows default for `AZURE_CONFIG_DIR`, or else the same path
  through `\\wsl.localhost`.
- Plugins are kept separately, one folder per account under
  `%LOCALAPPDATA%\Switchboard\windows\`, so neither side rewrites the other's.

Hooks, a status line and other settings that run a command run as they are written.
Switchboard names them when it starts the session.

## Shared setup for every account

With several accounts, the folder `~/.claude-shared` in WSL can hold what every one of
them should get. Switchboard applies it to an account each time you pick that account:

- `mcp-servers.json`: MCP servers by name, in the form `claude mcp add-json` takes. Each
  is added at user scope when it is missing and replaced when it differs, never removed.
- `settings.json`: its `env` entries go into every account's settings.
- `bin/`: helper scripts that those files point to, such as a `headersHelper`.

In both files, write `@HOME@` for your WSL home and `@SHARED@` for the shared folder, so
they work unchanged under another Linux user name. For example:

```json
{
  "docs": {
    "type": "http",
    "url": "https://mcp.example.com/docs",
    "headersHelper": "@SHARED@/bin/docs-headers.sh"
  },
  "local-tool": {
    "command": "@HOME@/.local/bin/local-tool",
    "args": ["serve"]
  }
}
```

Your own skills in `~/.claude/skills` (the `Default` account's) are linked into every other
account as well. After you change the folder, `~/.claude-launcher/sync-profile.sh --all`
applies it to every account at once. Add `--dry-run` to only show what would change, or
use `--check` to see what the folder holds and what this PC lacks for it.

**On another PC:** the folder holds your own servers and scripts, so it is not part of this
repository. Copy it over (its `backups/` can stay behind) and give its path to
`Setup-Switchboard.bat`, which checks it and puts it in place. The other way is
`sync-profile.sh --import <folder>`. A stdio server whose program is not installed on the
new PC yet is skipped until it is, and Setup names those servers. Sign-ins that the helper
scripts rely on, such as `az login`, have to be done on each PC.

## Updating

From the Switchboard folder:

```bash
git pull
```

Your `switchboard.local.json` and shortcut are untouched by updates.

## Troubleshooting

| Problem | What to do |
|---|---|
| Windows says it protected your PC when starting a `.bat` | The files came from a downloaded ZIP. Click *More info* → *Run anyway*, or clone the repository with git instead. |
| "Could not determine HOME in WSL distribution" | The configured distribution does not exist on this PC. Run `Setup-Switchboard.bat` again. |
| No projects listed | Press `N` on the projects screen, or clone a repository into the projects folder. |
| No *Open a new agent* in a project | The folder is not a git repository or has no commits yet. Run `git init` there and make a first commit (or ask Claude to). |
| VS Code does not open | `code .` has to work inside Ubuntu, which needs the WSL extension in VS Code. |
| A project open in VS Code has no *open* mark | Install the Claude Code extension in VS Code. In a window connected to WSL it installs on the WSL side, and from then on every window tells Switchboard what it has open. |
| An MCP server works in WSL but not with `P` | `P` carries over the account's own servers (user scope). A server in a project's `.mcp.json` belongs to that project, and `P` starts in your Windows home. Switchboard lists the servers it runs in WSL, and any settings it left as written, when the session starts. |
| An account shows *not signed in*, or *sign-in expired* in orange | Select it to sign in. An expired account keeps its settings and history; its plan, tier and usage stay frozen until you do. |
| The browser sign-in works but the account stays *not signed in* | Switchboard keeps Claude's reason on screen after a failed sign-in - read the line after *Signing in…*. If the browser shows a code, paste it at *Paste code here if prompted*. |
| Switchboard says your Ubuntu shell sets `CLAUDE_CONFIG_DIR` | A line in `~/.bashrc` (or `/etc/bash.bashrc`) used to override the account picked in Switchboard, so sign-ins and sessions went to that folder instead. Switchboard now keeps your pick, and adds a marked block at the end of `~/.bashrc` (backup in `~/.claude-launcher/`) so VS Code terminals do too; your own line stays as it is. Sign in again to any account that stayed *not signed in* because of it. |
