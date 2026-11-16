# Dotfiles symlinked on my machine

Each top-level directory is a stow package mirroring `$HOME`
(e.g. `nvim/.config/nvim` -> `~/.config/nvim`). `.stowrc` sets the target to `~`.

### Install with stow:
```bash
./setup.sh              # stow all packages (adds hammerspoon on macOS)
stow nvim               # stow a single package
stow -R nvim            # restow after adding/removing files
stow -D nvim            # remove a package's symlinks
stow -n -v nvim         # dry run
stow --adopt copilot    # take over an existing file in ~ (then check git diff)
```

`autohotkey/` is Windows-only and not stowed.
