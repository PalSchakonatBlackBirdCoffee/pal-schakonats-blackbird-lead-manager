# Runs when Claude Code starts in this project (SessionStart hook in .claude/settings.json).
# Pulls the latest shared files from GitHub. Prints a note for Claude only when the user must act.
# Never overwrites local changes: if a pull is not a clean fast-forward, it is skipped and reported.

Set-Location (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent)

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    'Project update: Git is not installed, so this copy cannot update from GitHub. Tell the user and offer to follow "Connect to GitHub" in README.md.'
    exit 0
}

if (-not (Test-Path .git)) {
    'Project update: this folder is not connected to GitHub (it was downloaded as a ZIP). Tell the user and offer to follow "Connect to GitHub" in README.md.'
    exit 0
}

$out = git pull --ff-only --quiet 2>&1
if ($LASTEXITCODE -ne 0) {
    "Project update: git pull failed, so this copy may be out of date. Tell the user. Git said: $out"
}
exit 0
