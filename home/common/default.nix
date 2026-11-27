{
  lib,
  outputs,
  pkgs,
  ...
}: {
  nixpkgs = {
    # You can add overlays here
    overlays = [
      # Add overlays your own flake exports (from overlays and pkgs dir):
      outputs.overlays.additions
      outputs.overlays.modifications
      outputs.overlays.stable-packages

      # You can also add overlays exported from other flakes:
      # neovim-nightly-overlay.overlays.default
      # rust-overlay.overlays.default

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
      # Workaround for https://github.com/nix-community/home-manager/issues/2942
      allowUnfreePredicate = _: true;
    };
  };

  # The flake's own nixpkgs instances already allow unfree (this file, hosts/common,
  # overlays, flake.nix). This adds the *impure* config file that the nix CLI reads
  # for anything outside a flake — `nix-build '<nixpkgs>'`, `nix-shell -p`, `nix-env`,
  # and `nix … --impure` — so unfree packages (docling, unrar, davinci, …) resolve
  # there too. It cannot affect bare flake refs (`nix shell nixpkgs#docling`), which
  # nix always evaluates purely; that needs `--impure` plus the env var (see the
  # `nix-unfree` alias).
  home.file.".config/nixpkgs/config.nix".text = ''
    { allowUnfree = true; }
  '';

  nix = {
    package = lib.mkDefault pkgs.nix;
    settings = {
      experimental-features = ["nix-command" "flakes"];
      warn-dirty = false;
    };
  };
}
