{
  lib,
  pkgs,
  config,
  meridian,
  ...
}: {
  imports = [meridian.homeModules.default];

  services.meridian = {
    enable = true;
    environment = {
      CLAUDE_CONFIG_DIR = config.programs.claude-code.configDir;
      # https://github.com/anthropics/claude-code/issues/97074
      CLAUDE_CODE_ENTRYPOINT = "opencode";
      MERIDIAN_PROFILES = builtins.toJSON [
        {
          id = "default";
          type = "claude-max";
          claudeConfigDir = config.programs.claude-code.configDir;
        }
      ];
    };
    settings = {
      defaultAgent = "opencode";
      pluginConfig = [
        {path = meridian.legacyPackages.${pkgs.stdenv.hostPlatform.system}.meridianPlugins.opencode-scrub.path;}
      ];
    };
  };

  # meridian's hm module only ships a systemd unit, run it via launchd on darwin with the same env.
  launchd.agents.meridian = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [(lib.getExe config.services.meridian.package)];
      EnvironmentVariables =
        builtins.listToAttrs (map (quoted: let
          # entries are systemd-quoted: "NAME=value" with \" and \\ escapes
          x = builtins.replaceStrings ["\\\"" "\\\\"] ["\"" "\\"] (lib.removeSuffix "\"" (lib.removePrefix "\"" quoted));
          name = builtins.elemAt (builtins.match "([^=]*)=.*" x) 0;
        in {
          inherit name;
          value = lib.removePrefix "${name}=" x;
        })
        config.systemd.user.services.meridian.Service.Environment)
        # launchd doesn't set USER, and claude looks up its keychain credentials by it (else loggedIn: false).
        // {
          USER = config.home.username;
          NODE_EXTRA_CA_CERTS = "/etc/ssl/certs/ca-certificates.crt";
        };
      KeepAlive = true;
      RunAtLoad = true;
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/meridian.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/meridian.log";
    };
  };

  home.packages = [pkgs.browse];

  programs.opencode = {
    enable = true;
    # Let nvim (claudecode.nvim) hand its ide server's auth token through the env, next to
    # OPENCODE_EDITOR_SSE_PORT, instead of opencode reading ~/.claude/ide lockfiles.
    package = pkgs.opencode.overrideAttrs (old: {
      # Copy inside tmux: https://github.com/anomalyco/opencode/issues/50208
      patches = (old.patches or []) ++ [./opencode-tmux-osc52.patch];
      postPatch =
        old.postPatch
        + ''
          substituteInPlace packages/tui/src/context/editor.ts \
            --replace-fail 'source: `env:''${port}`,' 'source: `env:''${port}`, authToken: process.env.OPENCODE_EDITOR_AUTH_TOKEN,'
          # A tmux session attached over ssh hands SSH_CONNECTION to new panes, opentui then treats the
          # terminal as remote and skips env detection (FORCE_HYPERLINK, TMUX), so no OSC 8 links.
          # Under tmux the terminal we write to is always local.
          substituteInPlace packages/tui/src/app.tsx \
            --replace-fail 'useMouse: config.mouse,' 'useMouse: config.mouse, remote: process.env.TMUX ? false : undefined,'
          # Clicked links open in opencode's own process, so over ssh they'd land on this box's browser.
          # open-url forwards them to the machine we sshed from.
          substituteInPlace packages/util/src/open.ts \
            --replace-fail 'return open(url.href)' 'return import("node:child_process").then(({ execFile }) => void execFile("${lib.getExe pkgs.open-url}", [url.href], () => {}))'
        '';
      # opentui doesn't emits OSC 8 for tmux/nvim
      # and can't detect kitty graphics through tmux (falls back to blocks), force it (passthrough)
      postFixup =
        (old.postFixup or "")
        + ''
          wrapProgram $out/bin/opencode --set-default FORCE_HYPERLINK 1 \
            --set-default CLAUDE_CODE_ENTRYPOINT opencode \
            --set-default OPENTUI_IMAGE_PROTOCOL kitty
        '';
    });
    context = builtins.readFile ./global.md;
    settings = {
      update = "disable";
      model = "anthropic/claude-opus-5-5";
      agents.title.model = "anthropic/claude-haiku-4-5";
      websearch = false;
      plugins = [
        "${config.services.meridian.package}/lib/meridian/dist/meridian-v2"
        "@mohak34/opencode-notifier"
        # opencode only loads directories (server.ts for the server, tui.ts for the tui).
        "${pkgs.runCommand "opencode-jj" {} ''
          cp -r ${./opencode-jj} $out
          chmod -R u+w $out
          substituteInPlace $out/server.ts --replace-fail @jj@ ${lib.getExe config.programs.jujutsu.package}
        ''}"
        "${pkgs.runCommand "opencode-github" {} ''
          cp -r ${./opencode-github} $out
          chmod -R u+w $out
          substituteInPlace $out/server.ts \
            --replace-fail @jj@ ${lib.getExe config.programs.jujutsu.package} \
            --replace-fail @gh@ ${lib.getExe pkgs.gh}
        ''}"
      ];
      mcp.servers.browse = {
        type = "local";
        command = [(lib.getExe pkgs.browse) "mcp"];
      };
      mcp.servers.vitrine = {
        type = "remote";
        url = "https://vitrine.sdg.moe/mcp";
      };
      providers.anthropic.settings = {
        apiKey = "x";
        baseURL = "http://${config.services.meridian.settings.host}:${toString config.services.meridian.settings.port}/v1";
      };
      providers.anthropic.models.claude-opus-5-5.settings = {
        thinking = {
          type = "adaptive";
          display = "summarized";
        };
        effort = "high";
      };
    };
  };

  # cli.json is installed as a writable file in the activation below instead
  # opencode needs to update it at runtime (e.g. theme mode, thinking toggle).
  home.activation.opencodeWritableCli = lib.hm.dag.entryAfter ["writeBoundary"] ''
    install -Dm644 ${(pkgs.formats.json {}).generate "opencode-cli.json" {
      "$schema" = "https://opencode.ai/v2/cli.json";
      theme.name = "catppuccin";
      diffs.view = "unified";
      tabs.mode = "off";
      session.sidebar = "hide";
      prompt.image_preview = true;
      session.image_preview = true;
      keybinds = {
        "variant.cycle" = "ctrl+n";
        "prompt.clear" = "ctrl+u";
        "session.interrupt" = "ctrl+c";
        "app.exit" = "ctrl+d,<leader>q";
        "input.submit" = "ctrl+s";
        "input.newline" = "return";
        "input.undo" = "ctrl+y,ctrl+z";
        "input.redo" = "ctrl+shift+y,ctrl+shift+z";
        "terminal.suspend" = "none";
        "prompt.autocomplete.select" = "return,ctrl+h";
      };
    }} "${config.xdg.configHome}/opencode/cli.json"
  '';

  xdg.configFile."opencode/opencode-notifier.json".text = builtins.toJSON {
    sound = false;
    showSessionTitle = true;
  };
}
