{
  lib,
  pkgs,
  hostFacts,
  edgeFacts,
  homelabFacts,
  ...
}:
let
  hasDeterminate = builtins.pathExists "/usr/local/bin/determinate-nixd";
  buildMachines = [
    {
      hostName = "lasthaze-homelab";
      sshUser = "root";
      protocol = "ssh-ng";
      systems = [ "x86_64-linux" ];
      maxJobs = 4;
      supportedFeatures = [ "big-parallel" ];
    }
  ];
  trustedUsers = [
    "@admin"
    hostFacts.username
  ];
  buildLimits = {
    cores = 4;
    max-jobs = 1;
  };
  devProfile = {
    root = "agent-harness";
    path = "claude/instructions/dev-profile.md";
  };
in
{
  imports = [ ./manifest.nix ];

  determinateNix = {
    enable = hasDeterminate;
    distributedBuilds = true;
    inherit buildMachines;
    customSettings = buildLimits // {
      trusted-users = trustedUsers;
      builders = "@/etc/nix/machines";
      builders-use-substitutes = true;
    };
  };

  nix = lib.mkIf (!hasDeterminate) {
    settings = buildLimits // {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      trusted-users = trustedUsers;
    };
    distributedBuilds = true;
    inherit buildMachines;
    channel.enable = false;
  };

  system.stateVersion = 6;

  security.pam.services.sudo_local.touchIdAuth = true;

  fonts.packages = with pkgs; [
    nerd-fonts.geist-mono
    nerd-fonts.fira-code
    cascadia-code
  ];

  power.sleep = {
    display = 3;
    computer = 30;
  };

  security.sudo.extraConfig = ''
    ${hostFacts.username} ALL = (root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  '';

  users.users.${hostFacts.username} = {
    name = hostFacts.username;
    home = hostFacts.homeDir;
  };

  programs.fish.enable = true;

  system.activationScripts.postActivation.text = ''
    fishPath="/run/current-system/sw/bin/fish"

    if ! grep -qxF "$fishPath" /etc/shells; then
      echo "Adding $fishPath to /etc/shells" >&2
      echo "$fishPath" >> /etc/shells
    fi

    currentShell=$(/usr/bin/dscl . -read /Users/${hostFacts.username} UserShell 2>/dev/null | awk '{print $2}')
    if [ "$currentShell" != "$fishPath" ]; then
      echo "Setting ${hostFacts.username}'s login shell to $fishPath" >&2
      /usr/bin/dscl . -change /Users/${hostFacts.username} UserShell "$currentShell" "$fishPath"
    fi
  '';

  environment.variables = hostFacts.sharedEnv;

  agentHarness.checkout = hostFacts.sharedEnv.AGENT_HARNESS;

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "bkp";

    users.${hostFacts.username} =
      { config, ... }:
      {
        my.resticprofile.monitor = edgeFacts.monitor;
        my.resticprofile.hub = homelabFacts.resticHub;
        my.mac-metrics = {
          host = "lasthaze-mbp";
          inherit (homelabFacts) prometheus;
        };
        programs.bash.enable = true;
        programs.bash.historyFile = "${hostFacts.homeDir}/.local/state/bash/history";
        home.activation.xdgHistoryDirs = {
          after = [ "writeBoundary" ];
          before = [ ];
          data = ''
            /bin/mkdir -p -m 700 "${hostFacts.homeDir}/.local/state/bash" "${hostFacts.homeDir}/.local/state/less"
          '';
        };
        programs.zsh.enable = true;
        programs.zsh.envExtra = ''
          autoload -Uz add-zsh-hook
          _sync_tz() {
            local tz
            tz=$(command git config --get user.timezone 2>/dev/null)
            if [ -n "$tz" ]; then export TZ=$tz; else unset TZ; fi
          }
          add-zsh-hook chpwd _sync_tz
          _sync_tz
        '';

        home.sessionPath = hostFacts.sharedPath;

        home.sessionVariables = hostFacts.sharedEnv;

        agentHarness.checkout = hostFacts.sharedEnv.AGENT_HARNESS;

        home.stateVersion = "25.05";
        home.username = hostFacts.username;
        home.homeDirectory = hostFacts.homeDir;

        targets.darwin.currentHostDefaults."com.apple.ImageCapture" = {
          disableHotPlug = true;
        };

        nixLink = {
          enable = true;
          liveBase = "${hostFacts.homeDir}/Development/yoshintame";
          defaults = {
            link = {
              relink = true;
              create = true;
              force = true;
            };
            clean = {
              recursive = true;
            };
          };
          clean = [
            "~/.dotfiles"
            "~/.config"
          ];

          links = lib.mkMerge [
            { "~/.config/packages" = "hosts/lasthaze-mbp/packages"; }
            (lib.mkIf config.agentHarness.claude.enable {
              "~/Development/CLAUDE.md" = devProfile;
              "~/.local/share/worktrees/CLAUDE.md" = devProfile;
              "~/.paseo/worktrees/CLAUDE.md" = devProfile;
            })
          ];
        };
      };
  };
}
