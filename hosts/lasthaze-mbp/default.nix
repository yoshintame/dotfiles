{
  pkgs,
  hostFacts,
  edgeFacts,
  homelabFacts,
  ...
}:
{
  imports = [ ./manifest.nix ];

  system.stateVersion = 6;

  security.pam.services.sudo_local.touchIdAuth = true;

  fonts.packages = with pkgs; [
    nerd-fonts.geist-mono
    nerd-fonts.fira-code
    cascadia-code
  ];

  agentHarness.checkout = hostFacts.sharedEnv.AGENT_HARNESS;

  home-manager.users.${hostFacts.username} = {
    my.resticprofile.monitor = edgeFacts.monitor;
    my.resticprofile.hub = homelabFacts.resticHub;
    my.mac-metrics = {
      host = "lasthaze-mbp";
      inherit (homelabFacts) prometheus;
    };
    agentHarness.checkout = hostFacts.sharedEnv.AGENT_HARNESS;

    home.stateVersion = "25.05";

    targets.darwin.currentHostDefaults."com.apple.ImageCapture" = {
      disableHotPlug = true;
    };

    nixLink = {
      liveBase = "${hostFacts.homeDir}/Development/yoshintame";
      links."~/.config/packages" = "hosts/lasthaze-mbp/packages";
    };
  };
}
