# Påls Lead Manager

Lead finder for Blackbird Coffee bookers. Start with `CLAUDE.md`.

Repo: https://github.com/PalSchakonatBlackBirdCoffee/pal-schakonats-blackbird-lead-manager

## Get it

Install Git first (`winget install --id Git.Git -e`), then clone. Do not download the ZIP: a ZIP copy
cannot update itself.

```
git clone https://github.com/PalSchakonatBlackBirdCoffee/pal-schakonats-blackbird-lead-manager.git
```

Open the folder in Claude Code and trust it when asked.

## Updates

Every time Claude Code starts in this folder, `.claude/hooks/update.ps1` pulls the latest version
from GitHub. Call lists and other local files are never touched. If the update cannot run, Claude
says so at the start of the session.

## Connect to GitHub

For a copy that was downloaded as a ZIP. Run in the project folder:

1. Install Git if missing: `winget install --id Git.Git -e`.
2. Connect without changing any file on disk:
   ```
   git init -b main
   git remote add origin https://github.com/PalSchakonatBlackBirdCoffee/pal-schakonats-blackbird-lead-manager.git
   git fetch origin
   git reset origin/main
   git branch --set-upstream-to=origin/main main
   ```
3. `git status` and `git diff` now show where this copy differs from GitHub. Most of it is GitHub
   being newer. Save anything added locally that is not on GitHub (for example new area notes in
   `references/sweden.md`).
4. Take the GitHub version: `git checkout -- .`. Put the saved local additions back.
