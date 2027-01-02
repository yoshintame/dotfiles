{
  config,
  lib,
  hostFacts,
  myLib,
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
in
myLib.mkModule config "nix" {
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
}
