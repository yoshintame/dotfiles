{ flakeRoot, ... }:
{
  imports = [ ./manifest.nix ];

  networking.hostName = "lasthaze-gaming";

  system.stateVersion = "25.05";

  windows = {
    enable = true;
    flake = "${flakeRoot}#lasthaze-gaming";
    users = {
      yoshintame = { };
      ksoosha = { };
    };
    capabilities = [ "NetFX3~~~~" ];
    winget = {
      bundle = ./windows/winget.bundle.json;
      bundleFile = "${flakeRoot}/hosts/lasthaze-gaming/windows/winget.bundle.json";
    };
  };

  home-manager.users.yoshintame.home = {
    stateVersion = "25.05";
    sessionVariables.DOTFILES = flakeRoot;
  };
}
