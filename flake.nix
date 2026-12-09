{
  inputs = {
    nixpkgs.url = "nixpkgs/nixpkgs-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    impermanence.url = "github:nix-community/impermanence";
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";
    nix-darwin = {
      url = "github:LnL7/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nixos-avf.url = "github:nix-community/nixos-avf";
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    neovim-nightly. url = "github:nix-community/neovim-nightly-overlay";
    zen-browser = {
      url = "github:youwen5/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    meridian.url = "github:rynfar/meridian";
    noctalia.url = "github:noctalia-dev/noctalia-shell";
    noctalia-greeter.url = "github:noctalia-dev/noctalia-greeter";
  };

  outputs = {
    nixpkgs,
    neovim-nightly,
    nixos-hardware,
    ...
  } @ inputs: let
    overlays = {
      nixpkgs.overlays = [
        (import ./overlays inputs)
        nvim-overlay
      ];
    };

    mkSystem = import ./lib/mksystem.nix (inputs // {inherit overlays inputs;});
    eachSystem = nixpkgs.lib.genAttrs nixpkgs.lib.systems.flakeExposed;

    nvim-overlay = final: prev:
      import ./nvim (inputs
        // {
          pkgs = prev.pkgs;
          lib = nixpkgs.lib;
        });
  in {
    nixosConfigurations.fuhen = mkSystem "fuhen" {
      env = "niri";
      custom = [
        nixos-hardware.nixosModules.tuxedo-infinitybook-pro14-gen7
        ./modules/cli/nix/secureboot.nix
        {
          services.sshd.enable = true;
        }
      ];
      customHome = [
        ({pkgs, ...}: {
          home.packages = with pkgs; [slack];
        })
      ];
    };

    nixosConfigurations.kujima = mkSystem "kujima" {
      env = "none";
      system = "aarch64-linux";
      avf = true;
    };

    darwinConfigurations."zroux-mac" = mkSystem "zroux-mac" {
      env = "none";
      user = "zroux";
      system = "aarch64-darwin";
      darwin = true;
      custom = [
        {
          # waiting for gnupg agents to be ported
          system.primaryUser = "zroux";
        }
      ];
      customHome = [
        ./modules/gui/ghostty.nix
        ({
          pkgs,
          lib,
          ...
        }: let
          dotnet = with pkgs.dotnetCorePackages;
            combinePackages [
              sdk_10_0
              sdk_9_0
              sdk_8_0
              aspnetcore_10_0
              aspnetcore_9_0
              aspnetcore_8_0
            ];
          agentContext = ''
            # Datadog

            - Read Datadog logs with `pup`, with the site set to `datadoghq.eu` (`DD_SITE=datadoghq.eu pup ...`).

            # DevopsDashboard (dd)
            - Call dd's API (dd.lucca.tech) with `lucca dd api`, it takes the same args as `curl` and is auto-authenticated.
          '';
        in {
          home.packages = with pkgs; [
            nodejs
            volta
            dotnet
            dotnet-ef
            csharprepl
            kubernetes-helm
            colima
            kubelogin-oidc
            kustomize
            docker
            kubebuilder
            kubeseal
            sqlcmd
            go
            datadog-pup
            go-task
          ];
          home.sessionVariables = rec {
            DOTNET_ROOT = "${dotnet}/share/dotnet";
            DOTNET_ROOT_X64 = DOTNET_ROOT;
            DOTNET_ROOT_ARM64 = DOTNET_ROOT;
            DOTNET_HOST_ROOT = DOTNET_ROOT;
            DOTNET_MULTILEVEL_LOOKUP = 0;
            SKIP_DEVTOOLS_UPDATE_CHECK = "true";
            DEVTOOLS_HELM_NO_PIN = "true";
            LUCCA_KUBE_CONTEXT = "lucca";
          };
          home.sessionPath = [
            "$HOME/.dotnet/tools"
            "$HOME/.local/bin"
          ];
          programs.opencode.settings.mcp.servers.lucca-gateway = {
            type = "remote";
            url = "https://mcp.infra.private.o11y.lucca.tech/mcp";
          };
          programs.claude-code.mcpServers.lucca-gateway = {
            type = "http";
            url = "https://mcp.infra.private.o11y.lucca.tech/mcp";
          };
          programs.opencode.context = lib.mkAfter agentContext;
          xdg.configFile."claude/CLAUDE.md".text = lib.mkAfter agentContext;
        })
      ];
    };

    packages = eachSystem (system: let
      pkgs = import nixpkgs {
        inherit system;
        overlays = [(import ./overlays inputs) nvim-overlay];
        config.allowUnfree = true;
      };
    in rec {
      default = nvim;
      nvim = pkgs.nvim;
      claude-mux = pkgs.claude-mux;
    });

    devShells = eachSystem (system: let
      pkgs = import nixpkgs {
        inherit system;
        overlays = [(import ./overlays inputs) nvim-overlay];
        config.allowUnfree = true;
      };
    in rec {
      default = pkgs.mkShell {
        inputsFrom = [nvim-lua];
        packages = with pkgs; [go-task];
      };
      nvim-lua = pkgs.mkShell {
        name = "nvim-lua";
        shellHook = ''
          ln -fs ${pkgs.nvim-luarc} .luarc.json
        '';
      };
    });

    overlays = rec {
      default = nvim;
      nvim = nvim-overlay;
    };
  };
}
