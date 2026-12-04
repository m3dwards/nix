{ config, lib, pkgs, ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/common.nix
    ../../modules/ccache.nix
    ../../modules/users.nix
    ../../modules/ssh.nix
    ../../modules/guix.nix
    ../../modules/podman.nix
  ];

  networking.hostName = "buildcorsair";

  # Bootloader (systemd-boot / UEFI).
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # Use the latest kernel.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Networking is managed by NetworkManager.
  networking.networkmanager.enable = true;

  # This host is LAN-only (see modules/ssh.nix). Hermes A2A (9900) and
  # web dashboard (9119) for LAN peers / your browser.
  networking.firewall.allowedTCPPorts = [
    9900
    9119
  ];

  # nix-ld: provide a real dynamic loader at /lib64 so generic (non-NixOS)
  # dynamically linked binaries can run. Needed because Hermes's bundled
  # Python 3.14 (python-build-standalone) is a glibc-dynamic build; without
  # this it dies on exit 127 with the stub-ld message, which makes bare
  # `python`/`python3` unusable (home-manager's python3.13 still works).
  programs.nix-ld.enable = true;

  # Libraries for the generic (non-NixOS) ELFs Hermes downloads itself. The
  # automation Chromium that pm stages under ~/.hermes/tools is a Playwright
  # browser: it wants /lib64/ld-linux and these sonames, and dies with exit
  # 127 ("libglib-2.0.so.0: cannot open shared object file") without them.
  # lib.getLib matters: glib's default output is its -bin, so a bare `glib`
  # contributes no libraries to the loader path.
  programs.nix-ld.libraries = map lib.getLib (with pkgs; [
    glib
    nss
    nspr
    at-spi2-atk
    at-spi2-core
    dbus
    cups
    expat
    libxcb
    libxkbcommon
    alsa-lib
    mesa
    libgbm
    libX11
    libXext
    cairo
    pango
    systemd
    libXcomposite
    libXdamage
    libXfixes
    libXrandr
  ]);

  # Locale / time / keyboard.
  time.timeZone = "Europe/London";
  i18n.defaultLocale = "en_GB.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_GB.UTF-8";
    LC_IDENTIFICATION = "en_GB.UTF-8";
    LC_MEASUREMENT = "en_GB.UTF-8";
    LC_MONETARY = "en_GB.UTF-8";
    LC_NAME = "en_GB.UTF-8";
    LC_NUMERIC = "en_GB.UTF-8";
    LC_PAPER = "en_GB.UTF-8";
    LC_TELEPHONE = "en_GB.UTF-8";
    LC_TIME = "en_GB.UTF-8";
  };
  console.keyMap = "uk";

  # KDE Plasma 6 desktop on X11 with the SDDM display manager.
  services.xserver.enable = true;
  services.xserver.xkb = {
    layout = "gb";
    variant = "";
  };
  services.displayManager.sddm.enable = true;
  services.desktopManager.plasma6.enable = true;

  # Printing.
  services.printing.enable = true;

  # Sound via PipeWire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  programs.firefox.enable = true;

  # Allow all unfree packages on this desktop machine.
  nixpkgs.config.allowUnfree = true;

  # Desktop-specific additions to the shared 'max' user.
  users.users.max = {
    description = "Max";
    extraGroups = [ "networkmanager" ];
    packages = with pkgs; [
      kdePackages.kate
    ];
    linger = true;
  };
}
