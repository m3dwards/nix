{ pkgs, lib, config, hermes-agent, nixpkgs-cursor, ... }:
let
  # cursor-cli and antigravity-cli (agy) are unfree and only in unstable. This
  # import is per-platform so the same module works for buildcorsair
  # (x86_64-linux) and the Mac (aarch64-darwin).
  agentPkgs = import nixpkgs-cursor {
    system = pkgs.stdenv.hostPlatform.system;
    config.allowUnfreePredicate = pkg:
      builtins.elem (nixpkgs-cursor.lib.getName pkg) [
        "cursor-cli"
        "antigravity-cli"
      ];
  };

  # Secrets stay outside the Nix store. Create/maintain this file yourself
  # (0600). On buildcorsair it should contain at least:
  #   OLLAMA_API_KEY=...
  #   A2A_PEER_TOKENS=hpminihermes:<token>
  hermesSecretsFile = "${config.home.homeDirectory}/.hermes/secrets.env";
in
{
  imports = [
    hermes-agent.homeManagerModules.default
  ];

  home.packages = [ agentPkgs.cursor-cli ]
    # The Antigravity CLI is a Linux-side agent client; the Mac keeps cursor.
    ++ lib.optionals pkgs.stdenv.isLinux [ agentPkgs.antigravity-cli ];

  programs.hermes-agent.enable = true;

  # Always-on messaging/A2A gateway on Linux only (buildcorsair). The Mac
  # keeps the CLI via programs.hermes-agent; enable services there later if
  # wanted. Requires users.users.<name>.linger = true on NixOS.
  services.hermes-agent = lib.mkIf pkgs.stdenv.isLinux {
    enable = true;
    gateway.enable = true;
    # `hermes gateway` needs the `run` subcommand for a foreground ExecStart.
    extraArgs = [ "run" ];

    # Web UI + API on the LAN (auth gate engages for non-loopback binds).
    # Set username/password once with an interactive:
    #   hermes dashboard --host 0.0.0.0 --port 9119 --no-open
    # before/after switch, or the unit fails closed with no provider.
    backend = {
      mode = "dashboard";
      host = "0.0.0.0";
      port = 9119;
    };

    # Non-secret process env → written into ~/.hermes/.env on activation.
    environment = {
      A2A_AGENT_NAME = "buildcorsair";
      A2A_HOST = "0.0.0.0";
      A2A_PORT = "9900";
      A2A_TRUSTED_PEERS = "hpminihermes";
      A2A_PUBLIC_URL = "http://192.168.1.129:9900";
      # Host/Origin clients use when opening the dashboard on the LAN.
      HERMES_DASHBOARD_PUBLIC_URL = "http://192.168.1.129:9119";
    };

    # Secret keys only — path must be a string (not a Nix path literal).
    environmentFiles = [ hermesSecretsFile ];

    # Deep-merged into ~/.hermes/config.yaml; other keys (e.g. model from
    # `hermes model`) are preserved.
    settings = {
      agent.reasoning_effort = "high";
      # Self-improvement notices ("💾 Self-improvement review: Skill X patched …") are noise on his
      # phone. "off" keeps the review running — it still patches skills and writes memory — and only
      # silences the chat notice. Per-platform override exists, but one setting covers every surface.
      display.memory_notifications = "off";
      # Memory budget. Default 2200 chars fills up in weeks; the limit is checked
      # per write, so raise it here rather than trimming hard-won facts.
      memory.memory_char_limit = 3000;
      gateway.platforms.a2a.enabled = true;
      # Telegram bot (@buildcorsairhermes_bot); the token lives in
      # ~/.hermes/secrets.env as TELEGRAM_BOT_TOKEN, merged into .env on activation.
      gateway.platforms.telegram.enabled = true;
      # Home target for this DM. `deliver = "all"` and a bare `telegram` cron
      # target resolve here. Must be declarative: on a managed (home-manager)
      # install /sethome's config/.env writes are refused, and it still replies
      # "Home channel set", so setting it in-chat silently does nothing.
      gateway.platforms.telegram.home_channel = {
        platform = "telegram";
        chat_id = "35916293";
        name = "Max";
      };
      # Cron output is a message to Max, not a job receipt. With the default (true) every
      # delivery arrives wrapped in "Cronjob Response: <name> (job_id: …) ------------- ... To
      # stop or manage this job, send me a new message", which reads like a machine talking.
      # Declarative because a managed install's own config writes are refused.
      cron.wrap_response = false;
    };
  };

  # Kanban dispatch spawns each worker through `systemd-run --user --scope`, which needs a user
  # bus or runtime dir. The unit inherits neither, so every worker spawn failed instantly with
  # "systemd-run --user --scope is unavailable" and a card sat in `ready` for twelve days while
  # nothing reported it (2026-11-02). The hermes module builds Service.Environment from a fixed
  # set and exposes no option to extend it, so this is a drop-in rather than a serviceConfig
  # merge: additive, cannot clobber HERMES_HOME/PATH, and rolled back with the generation.
  # Deliberately NOT DBUS_SESSION_BUS_ADDRESS: with XDG_RUNTIME_DIR alone `systemd-run --user
  # --scope` succeeds on this host, while adding the bus address makes it hang.
  xdg.configFile."systemd/user/hermes-agent.service.d/10-runtime-dir.conf".text = ''
    [Service]
    Environment=XDG_RUNTIME_DIR=%t
  '';

  # The unit's PATH is the module's fixed bin path (hermes, bash, coreutils, git) and has never
  # included the system profile, so `shutil.which("systemd-run")` returns None inside the gateway.
  # The probe then reports "systemd-run --user --scope is unavailable" with a message about a
  # missing user D-Bus session, which is wrong, and every kanban worker spawn is refused until the
  # board goes into infrastructure cooldown. `Environment=` replaces a variable rather than
  # appending, so the module's directories are restated here alongside the system profile and
  # systemd's own bin.
  xdg.configFile."systemd/user/hermes-agent.service.d/20-path.conf".text = ''
    [Service]
    Environment=PATH=/run/current-system/sw/bin:/etc/profiles/per-user/${config.home.username}/bin:${lib.makeBinPath [ config.services.hermes-agent.package pkgs.bashInteractive pkgs.coreutils pkgs.git pkgs.systemd ]}
  '';

  # Antigravity Remote Control, always on so the server can be driven from
  # antigravity.google.com (or the phone) with no terminal open. `agy
  # remote-control start` would be the vendor way, but it writes this unit by
  # hand with ExecStart pinned to the store path of the agy binary that ran
  # it: the next switch makes that path stale and a later GC deletes it, which
  # takes the daemon down without a word. Declaring the unit here re-points
  # ExecStart at the current generation on every switch instead. Consequence:
  # sign in with plain `agy`, do not run `remote-control start` (it would
  # fight this unit), and the daemon connects on its next restart.
  systemd.user.services.antigravity-cli-daemon = lib.mkIf pkgs.stdenv.isLinux {
    Unit = {
      Description = "Antigravity remote-control daemon (Gemini 4 Neon)";
      After = [ "network-online.target" ];
      Wants = [ "network-online.target" ];
    };
    Service = {
      # `serve` is the daemon entrypoint the vendor's own unit runs.
      ExecStart = "${agentPkgs.antigravity-cli}/bin/agy remote-control serve";
      WorkingDirectory = config.home.homeDirectory;
      # The user manager's default PATH carries no nix profile, and the agents
      # the daemon runs shell out to git and ripgrep.
      Environment = [
        "PATH=/run/current-system/sw/bin:/etc/profiles/per-user/${config.home.username}/bin:${lib.makeBinPath [ pkgs.coreutils pkgs.git pkgs.ripgrep ]}"
      ];
      # Signed out or offline is a retry, not a dead service.
      Restart = "always";
      RestartSec = 15;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
