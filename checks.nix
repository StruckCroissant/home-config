# Runtime config validation for flake checks.
#
# An eval only proves that the config files are generated and that the options
# type-check. Each config check loads a generated file with its real tool, so a
# config that the tool rejects fails `nix flake check`. The checks run offline,
# because every plugin that the configs use is a /nix/store path.
{ pkgs }:
rec {
  # Returns a derivation that runs `script` with `deps` on PATH and a fresh HOME.
  mkCheck = name: deps: script:
    pkgs.runCommand "check-${name}" { nativeBuildInputs = deps; } ''
      export HOME="$(mktemp -d)"
      ${script}
      touch "$out"
    '';

  # Returns one check for each config that the base modules generate in hmConfig.
  mkConfigChecks = hmConfig:
    let
      cfg = hmConfig.config;
      # The generated dotfiles tree (~/.config/tmux/tmux.conf, ~/.bashrc, …).
      files = cfg.home-files;
    in {
      # tmux parses its config when a server starts. A bad option or command
      # exits non-zero or writes to stderr.
      tmux = mkCheck "tmux" [ cfg.programs.tmux.package pkgs.bash ] ''
        export TERM=xterm SHELL="${pkgs.bash}/bin/bash" TMUX_TMPDIR="$HOME/tmux"
        mkdir -p "$TMUX_TMPDIR"
        tmux -f ${files}/.config/tmux/tmux.conf new-session -d \; kill-server 2> "$HOME/tmux.err" || {
          echo "tmux rejected the config:"; cat "$HOME/tmux.err"; exit 1; }
        if [ -s "$HOME/tmux.err" ]; then echo "tmux reported config errors:"; cat "$HOME/tmux.err"; exit 1; fi
      '';

      # git validates the config file when it lists it.
      git = mkCheck "git" [ cfg.programs.git.package ] ''
        git config --file ${files}/.config/git/config --list > /dev/null
      '';

      bash = mkCheck "bash" [ pkgs.bash ] ''
        bash -n ${files}/.bashrc
      '';

      # starship parses starship.toml when it prints the merged config.
      starship = mkCheck "starship" [ cfg.programs.starship.package ] ''
        STARSHIP_CONFIG=${files}/.config/starship.toml starship print-config > /dev/null
      '';

      # A Lua error at startup leaves exit 0, so stderr is also searched.
      neovim = mkCheck "neovim" [ cfg.programs.neovim.finalPackage ] ''
        nvim --headless '+qa' 2> "$HOME/nvim.err" || {
          echo "nvim exited non-zero:"; cat "$HOME/nvim.err"; exit 1; }
        if grep -qiE 'error|E[0-9]{3,}' "$HOME/nvim.err"; then
          echo "nvim emitted errors on startup:"; cat "$HOME/nvim.err"; exit 1
        fi
      '';
    };
}
