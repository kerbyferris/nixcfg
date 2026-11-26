{
  # Highlight, edit, and navigate code
  # https://nix-community.github.io/nixvim/plugins/treesitter/index.html
  programs.nixvim.plugins.treesitter = {
    enable = true;

    # Native (nvim-treesitter main branch) indentation options. These used to
    # live in `settings.indent`, which is the legacy `nvim-treesitter.configs`
    # API: on the main branch nixvim only forwards `settings` to
    # `require('nvim-treesitter.configs').setup()` when the legacy package is
    # present, so `settings.indent.disable` was silently inert here.
    indent = {
      enable = true;
      disable = [
        "ruby"
      ];
    };

    # TODO: Don't think I need this as nixGrammars is true which should atuo install these???
    settings = {
      ensureInstalled = [
        "bash"
        "c"
        "cpp"
        "diff"
        "html"
        "lua"
        "luadoc"
        "markdown"
        "markdown_inline"
        "query"
        "vim"
        "vimdoc"
      ];

      highlight = {
        enable = true;

        # Some languages depend on vim's regex highlighting system (such as Ruby) for indent rules.
        additional_vim_regex_highlighting = true;
      };

      # There are additional nvim-treesitter modules that you can use to interact
      # with nvim-treesitter. You should go explore a few and see what interests you:
      #
      #    - Incremental selection: Included, see `:help nvim-treesitter-incremental-selection-mod`
      #    - Show your current context: https://nix-community.github.io/nixvim/plugins/treesitter-context/index.html
      #    - Treesitter + textobjects: https://nix-community.github.io/nixvim/plugins/treesitter-textobjects/index.html
    };
  };
}
