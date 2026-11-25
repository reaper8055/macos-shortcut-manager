{ pkgs ? import <nixpkgs> {} }:

with pkgs;

mkShell {
    buildInputs = [
        # shell
        zsh
        # golang
        go
        gopls
        golangci-lint
        gofumpt
        # python
        pyright
        # web
        fnm
        nodejs
        yarn
        typescript
        typescript-language-server
        # unix-tools
        fd
        ripgrep
        # lua
        stylua
        lua-language-server
        # misc
        tree-sitter
    ];
    shellHook = ''
        export GIT_CONFIG_NOSYSTEM=true
        export GIT_CONFIG_SYSTEM="$HOME/.config/github/git_config_global"
        export GIT_CONFIG_GLOBAL="$HOME/.config/github/git_config_global"
    '';
}
