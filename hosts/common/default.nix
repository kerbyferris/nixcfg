# Common configuration for all hosts
{
  pkgs,
  lib,
  config,
  inputs,
  outputs,
  ...
}: {
  imports = [
    ./neovim
    ./users
    inputs.home-manager.nixosModules.home-manager
    inputs.nixvim.nixosModules.nixvim
  ];
  home-manager = {
    useUserPackages = true;
    extraSpecialArgs = {inherit inputs outputs;};
  };
  nix = {
    extraOptions = ''
      download-buffer-size = 104857600
    '';
  };
  nixpkgs = {
    # You can add overlays here
    overlays = [
      # Add overlays your own flake exports (from overlays and pkgs dir):
      outputs.overlays.additions
      outputs.overlays.modifications
      outputs.overlays.stable-packages

      # You can also add overlays exported from other flakes:
      # neovim-nightly-overlay.overlays.default

      # Or define it inline, for example:
      # (final: prev: {
      #   hi = final.hello.overrideAttrs (oldAttrs: {
      #     patches = [ ./change-hello-to-hi.patch ];
      #   });
      # })
    ];
    # Configure your nixpkgs instance
    config = {
      # Disable if you don't want unfree packages
      allowUnfree = true;
    };
  };

  # Enable networking
  networking.networkmanager.enable = true;

  # Disable EDNS0 in resolv.conf: Tailscale's MagicDNS resolver (100.100.100.100)
  # returns malformed packets for EDNS0 queries, which glibc rejects → sporadic
  # "server not found" for public domains (e.g. github.com). Plain DNS queries
  # get clean responses. Upstream bug: https://github.com/tailscale/tailscale/issues/8088
  networking.resolvconf.dnsExtensionMechanism = false;

  # Set your time zone.
  time.timeZone = "Europe/Lisbon";
  # time.timeZone = "Europe/Berlin";
  services.timesyncd.enable = true;
  services.geoclue2.enable = true;

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_AG";
    LC_IDENTIFICATION = "en_AG";
    LC_MEASUREMENT = "en_AG";
    LC_MONETARY = "en_AG";
    LC_NAME = "en_AG";
    LC_NUMERIC = "en_AG";
    LC_PAPER = "en_AG";
    LC_TELEPHONE = "en_AG";
    LC_TIME = "en_AG";
  };

  stylix = {
    enable = true;
    # Transient upstream lag, not a real mismatch: nixos-unstable moved to
    # 27.05 at the 26.11 branch-off (this flake's nixpkgs reports
    # system.nixos.release = 27.05, home-manager 27.05), while stylix's
    # master still declares release = "26.11" in stylix/release.nix.
    # Stylix bumps that value a few days after each NixOS release (bumps:
    # 25.11 on 2025-05-20, 26.11 on 2026-06-02), and the value is readOnly,
    # so there is no way to align it locally except by pinning this whole
    # system to 26.11. Both checks compare that number only.
    # Re-enable (delete these two lines) once stylix/release.nix says 27.05
    # on github:danth/stylix — the Home Manager half copies this option
    # through stylix.homeManagerIntegration, so one setting here covers both.
    enableReleaseChecks = false;
    base16Scheme = "${pkgs.base16-schemes}/share/themes/gruvbox-dark-medium.yaml";
    targets = {
      gtk.enable = true;
      kmscon.enable = false;
      nixvim.enable = false;
      qt.enable = lib.mkForce false;
    };
  };

  # Self-clearing reminder for the workaround above: fires on every evaluation
  # once stylix's declared release finally matches this system's, i.e. the
  # moment `stylix.enableReleaseChecks = false` can be deleted. Non-fatal.
  warnings = lib.optional (config.stylix.release == config.system.nixos.release) ''
    stylix now declares release "${config.stylix.release}", matching NixOS.
    The release-check workaround is obsolete: remove
    `stylix.enableReleaseChecks = false;` (and its comment) from
    hosts/common/default.nix, confirm the build prints no Stylix warnings,
    then drop the matching note from AGENTS.md.
  '';

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  services.flatpak.enable = true;

  services.interception-tools = {
    enable = true;
    plugins = with pkgs; [
      interception-tools-plugins.caps2esc
    ];
    udevmonConfig = ''
      - JOB: "${pkgs.interception-tools}/bin/intercept -g $DEVNODE |
              ${pkgs.interception-tools-plugins.caps2esc}/bin/caps2esc -m 1 |
              ${pkgs.interception-tools}/bin/uinput -d $DEVNODE"
        DEVICE:
          EVENTS:
            EV_KEY: [KEY_CAPSLOCK, KEY_ESC]
    '';
  };

  # Enable the X11 windowing system.
  # Configure keymap in X11
  services.xserver = {
    enable = true;
    xkb = {
      layout = "us";
      variant = "";
      # options = "ctrl:swapcaps,compose:ralt,altwin:swap_alt_win";
      options = "ctrl:swapcaps,compose";
    };
  };

  hardware.keyboard.zsa.enable = true;

  # Enable CUPS to print documents.
  services.printing.enable = true;

  services.printing.drivers = [pkgs.hplip];

  services.ipp-usb.enable = true;

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
  };

  home-manager.backupFileExtension = "BAK";

  programs.hyprland = {
    enable = true;
    xwayland.enable = true;
  };

  # Workaround for GNOME autologin: https://github.com/NixOS/nixpkgs/issues/103746#issuecomment-945091229
  systemd.services."getty@tty1".enable = false;
  systemd.services."autovt@tty1".enable = false;

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    base16-schemes
    coreutils
    dfu-util
    dig
    fd
    fh
    file
    gcc
    git
    git-crypt
    gnupg
    gnumake
    jq
    keymapp
    killall
    kmscon
    libinput
    nh
    pciutils
    procs
    python3
    ripgrep
    tree
    usbutils
    vim
    whois
    zip
  ];

  programs.gnupg.agent.enable = true;

  programs.zsh.enable = true;

  users.defaultUserShell = pkgs.zsh;

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    settings.PermitRootLogin = "no";
    allowSFTP = true;
  };

  # programs.ssh.startAgent = true;

  system.autoUpgrade.enable = true;
  system.autoUpgrade.dates = "weekly";

  nix = {
    settings = {
      experimental-features = ["nix-command" "flakes"];
      trusted-users = [
        "root"
        "kerby"
      ]; # Set users that are allowed to use the flake command
      auto-optimise-store = true;
    };
    gc = {
      automatic = true;
      dates = "daily";
      options = "--delete-older-than 14d";
    };
    optimise.automatic = true;
    registry =
      (lib.mapAttrs (_: flake: {inherit flake;}))
      ((lib.filterAttrs (_: lib.isType "flake")) inputs);
    #nixPath = [ "/etc/nix/path" ];
  };
}
