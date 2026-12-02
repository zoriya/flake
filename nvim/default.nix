{
  pkgs,
  lib,
  neovim-nightly,
  ...
}: let
  mkNvim = import ./nix/mknvim.nix {inherit pkgs lib;};
  astro-ls-wrapped = pkgs.runCommand "astro-language-server" {
    nativeBuildInputs = [pkgs.makeWrapper];
  } ''
    mkdir -p $out/bin
    makeWrapper ${pkgs.astro-language-server}/bin/astro-ls $out/bin/astro-ls \
      --prefix NODE_PATH : "${pkgs.typescript}/lib/node_modules"
  '';
  # mkPlugin = src: pname:
  #   (pkgs.vimUtils.buildVimPlugin
  #     {
  #       inherit pname src;
  #       version = src.lastModifiedDate;
  #     })
  #   .overrideAttrs {doCheck = false;};
in
  mkNvim {
    withNodeJs = false;
    withRuby = false;
    withPython3 = false;

    # opentui (opencode) emits SGR 0 inside OSC 8 links, which drops the link in nvim's terminal
    # (and so from tmux's fzf-url picker).
    package = neovim-nightly.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
      patches = (old.patches or []) ++ [./vterm-sgr-reset-keep-hyperlink.patch];
    });

    config = ./.;

    plugins = let
      catppuccin-nvim = let
        neovim = pkgs.neovim.override {
          configure.packages.catppuccin-nvim.start = [pkgs.vimPlugins.catppuccin-nvim];
        };
      in
        pkgs.runCommand "catppuccin-nvim" {
          pname = "catppuccin-nvim";
          version = pkgs.vimPlugins.catppuccin-nvim.version;
        } ''
          mkdir -p $out
          cp -r --no-preserve=mode,ownership ${pkgs.vimPlugins.catppuccin-nvim}/* $out
          rm -rf $out/doc $out/colors/*

          ${neovim}/bin/nvim -l ${./catppuccin.lua}
          rm $out/lua/colors/cached
          cd $out/lua/colors
          for flavor in *; do
            mv "$out/lua/colors/$flavor" "catppuccin-$flavor.lua"
            cat <<-eof > $out/colors/catppuccin-''${flavor}.lua
            if vim.g.colors_name == "catppuccin-$flavor" and vim.o.background ~= (vim.g.colors_name == "catppuccin-latte" and "light" or "dark") then
              dofile("$out/lua/colors/catppuccin-" .. (vim.o.background == "light" and "latte" or "mocha") .. ".lua")
            else
              dofile("$out/lua/colors/catppuccin-$flavor.lua")
            end
          eof
          done

          cat <<-eof > $out/colors/catppuccin.lua
          dofile("$out/lua/colors/catppuccin-" .. (vim.o.background == "light" and "latte" or "mocha") .. ".lua")
          eof
        '';
    in
      with pkgs.vimPlugins; {
        start = [
          lz-n
          catppuccin-nvim

          nvim-treesitter.withAllGrammars
          nvim-treesitter-textobjects
          vim-illuminate
          nvim-lspconfig
          (blink-cmp.overrideAttrs {
            # clashes with oil
            postPatch = "rm -rf doc/";
          })
          SchemaStore-nvim
          (conform-nvim.overrideAttrs {
            # clashes with oil
            postPatch = "rm doc/recipes.md";
          })

          oil-nvim
          harpoon2

          (mini-diff.overrideAttrs {
            patches = [./mini-diff-ignore-whitespace.patch];
          })
          jj-nvim
          vim-fugitive
          vim-rhubarb
          unclash-nvim

          nvim-surround
          # `cr` crashes on nvim nightly: https://github.com/nvim-mini/mini.nvim/issues/2534
          # fixed upstream, but not in a release yet (latest tag is v0.18.0)
          (mini-operators.overrideAttrs {
            src = pkgs.fetchFromGitHub {
              owner = "nvim-mini";
              repo = "mini.operators";
              rev = "9e0aa164b097c6cb45e59b9371c9347ac06eb822";
              hash = "sha256-3abEmagIuwj9SrTeIJYzzri8zUFmRDqjaAKoPNhqRgA=";
            };
          })
          mini-splitjoin
          vim-wordmotion
          increment-activator
          leap-nvim

          (snacks-nvim.overrideAttrs {
            postPatch = "rm -rf queries";
          })
          quicker-nvim

          sniprun

          vim-helm
          vim-sleuth
          auto-save-nvim

          noice-nvim
          statuscol-nvim
          mini-icons
          which-key-nvim
          lualine-nvim
          nvim-navic
          virt-column-nvim

          claudecode-nvim
        ];
        opt = [];
      };

    extraPackages = with pkgs; [
      open-url

      # telescope helpers
      fd
      ripgrep

      # lsp
      # see for helpers https://github.com/dundalek/lazy-lsp.nvim/blob/master/lua/lazy-lsp/servers.lua
      haskell-language-server
      rust-analyzer
      clang-tools
      roslyn-ls
      basedpyright
      typescript-language-server
      nil
      vscode-langservers-extracted # html, jsonls
      marksman
      mdx-language-server
      texlab
      helm-ls
      zls
      lua-language-server
      bash-language-server
      sqls
      biome
      tailwindcss-language-server
      astro-ls-wrapped
      typescript
      kdePackages.qtdeclarative # qmlls
      kotlin-lsp

      # gopls also needs go /shame
      gopls
      go
      # yaml-ls needs node /shame
      yaml-language-server
      nodejs
      # haskell-language-server needs ghc /shame
      ghc

      # formatter
      alejandra
      pgformatter
      csharpier
      ruff

      # repl
      usql
      mono
    ];

    extraConfig =
      #lua
      ''
        vim.lsp.config['astro'] = {
          init_options = {
            typescript = {
              tsdk = "${pkgs.typescript}/lib/node_modules/typescript/lib",
            },
          },
        }
        vim.lsp.config['mdx_analyzer'] = {
          init_options = {
            typescript = {
              enabled = true,
              tsdk = "${pkgs.typescript}/lib/node_modules/typescript/lib",
            },
          },
        }
      '';
  }
