{
  pkgs,
  lib,
  ...
}: {
  home.packages = [
    (pkgs.writeShellScriptBin "tmux-sessionizer" (builtins.readFile ./tmux-sessionizer.sh))
  ];

  programs.tmux = {
    enable = true;
    terminal = "tmux-256color";

    mouse = true;
    focusEvents = true;
    aggressiveResize = true;
    clock24 = true;

    historyLimit = 50000;
    # default is 500 which makes vim's esc slow, we do not want 0 because it won't be able to read osc
    escapeTime = 50;

    keyMode = "vi";
    prefix = "C-t";

    plugins = [
      {
        plugin = pkgs.tmuxPlugins.fzf-tmux-url;
        extraConfig =
          #tmux
          ''
            set -g @fzf-url-open "${lib.getExe pkgs.open-url}"
          '';
      }
    ];

    extraConfig =
      #tmux
      ''
        set -g status off
        set -s set-clipboard on
        # request clipboard from parent terminal instead of using tmux's internal buffer
        set -s get-clipboard request
        set -g extended-keys on
        set -as terminal-features "*:hyperlinks"
        # kitty graphics via passthrough (opencode/icat), tmux doesn't support them natively yet
        set -g allow-passthrough on

        # from tmux-sensible
        set -g display-time 4000
        set -g status-interval 5

        bind-key v copy-mode
        bind-key -T copy-mode-vi i send -X cancel
        bind-key -T copy-mode-vi v send -X begin-selection
        bind-key -T copy-mode-vi V send -X select-line
        bind-key -T copy-mode-vi y send -X copy-selection -- -x
        bind-key -T copy-mode-vi MouseDragEnd1Pane send-keys -X copy-selection -- -x
        bind-key -T copy-mode-vi Y send -X copy-end-of-line -- -x
        bind-key -T copy-mode-vi p { refresh-client -l; run -d0.05; paste-buffer; send -X cancel }

        bind-key [ copy-mode \; send-keys -X previous-prompt
        bind-key ] copy-mode \; send-keys -X next-prompt
        bind-key -T copy-mode-vi [ send-keys -X previous-prompt
        bind-key -T copy-mode-vi ] send-keys -X next-prompt

        bind-key f run-shell "tmux neww tmux-sessionizer"
        # Jump to the project bound to each slot (per-host, stored on disk).
        bind-key C-h run-shell "tmux-sessionizer --slot h"
        bind-key C-t run-shell "tmux-sessionizer --slot t"
        bind-key C-s run-shell "tmux-sessionizer --slot s"
        bind-key C-n run-shell "tmux-sessionizer --slot n"
        bind-key C-a switch-client -T setslot
        bind-key -T setslot h run-shell "tmux neww tmux-sessionizer --set h"
        bind-key -T setslot t run-shell "tmux neww tmux-sessionizer --set t"
        bind-key -T setslot s run-shell "tmux neww tmux-sessionizer --set s"
        bind-key -T setslot n run-shell "tmux neww tmux-sessionizer --set n"

        # suspend inner tmux (to allow nested sessions)
        bind @ { set prefix None; set key-table off }
        # NOTE: C-@ doesn't work since v3.5a (since tmux doesn't support kitty keyboard protocol)
        # Instead, we bind f11 and use kitty to remap C-@ to f11.
        bind -T off f11 { set -u prefix; set -u key-table }
      '';
  };
}
