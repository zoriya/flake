{
  pkgs,
  lib,
  config,
  ...
}: {
  imports = [
    ./nix/nix.nix
    ./nix/impermanence.nix
  ];

  security.sudo.wheelNeedsPassword = lib.mkForce true;
  security.sudo.extraConfig = ''
    Defaults  lecture="never"
  '';

  boot.loader = {
    # Hide the boot loader and show it only on keypress.
    timeout = 0;
    systemd-boot = {
      enable = true;
      configurationLimit = 4;
      # A real mode for hidpi
      consoleMode = "max";
    };
    efi.canTouchEfiVariables = true;
  };
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings = {
      server.allow-interfaces = [
        "wlo1"
        "eth0"
        "enp0s1"
        "wlan0"
        "eno1"
        "end0"
        "usbeth0"
      ];
      publish = {
        disable-publishing = false;
        publish-addresses = true;
        publish-workstation = true;
      };
    };
  };
  # avahi's allow-interfaces doesn't support globs, give usb ethernet adapters (docks/dongles) a stable name
  systemd.network.links."10-usbeth" = {
    matchConfig = {
      Type = "ether";
      Property = "ID_BUS=usb";
    };
    linkConfig.Name = "usbeth0";
  };
  services.automatic-timezoned.enable = true;
  environment.etc = lib.optionalAttrs config.services.geoclue2.enable {
    "geoclue/geoclue.conf".text = lib.mkAfter ''
      [ip]
      enable=true
      method=ichnaea
    '';
  };

  programs.dconf.enable = true;
  services.dbus.enable = true;

  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  environment.systemPackages = with pkgs; [
    docker-compose
    git
    man-pages
    man-pages-posix
    vim
    tmux
    jq
    mosh

    # https://github.com/NixOS/nixpkgs/issues/463295 (telepresence needs a system wide iptables)
    iptables
    telepresence2
  ];
  # also needed for telepresence
  programs.fuse.userAllowOther = true;

  programs.zsh.enable = true;
  environment.shells = with pkgs; [zsh];
  programs.nix-index-database.comma.enable = true;

  services.locate = {
    enable = true;
    package = pkgs.mlocate.overrideAttrs {makeFlags = ["dbfile=/var/cache/locate/locatedb"];};
    interval = "hourly";
    output = "/var/cache/locate/locatedb";
  };

  virtualisation.docker.enable = true;

  documentation = {
    enable = true;
    dev.enable = true;
    man = {
      enable = true;
      cache.enable = true;
    };
    info.enable = true;
    nixos.enable = true;
  };
}
