{ pkgs ? import <nixpkgs> {} }:

with pkgs;

mkShell {
    buildInputs = [
        nodejs
    ];
    shellHook = ''
        export GIT_CONFIG_NOSYSTEM=true
        if [ -f "$HOME/.config/github/git_config_global" ]; then
            export GIT_CONFIG_SYSTEM="$HOME/.config/github/git_config_global"
            export GIT_CONFIG_GLOBAL="$HOME/.config/github/git_config_global"
        fi
    '';
}
