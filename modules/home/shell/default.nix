{
  config,
  lib,
  pkgs,
  myLib,
  ...
}:
let
  stateHome = "${config.home.homeDirectory}/.local/state";
in
myLib.mkModule config "shell" (
  lib.mkMerge [
    {
      programs.fish.shellInit = builtins.readFile ./sync-tz.fish;
    }
    (lib.mkIf pkgs.stdenv.isDarwin {
      programs.bash.enable = true;
      programs.bash.historyFile = "${stateHome}/bash/history";

      home.activation.xdgHistoryDirs = {
        after = [ "writeBoundary" ];
        before = [ ];
        data = ''
          /bin/mkdir -p -m 700 "${stateHome}/bash" "${stateHome}/less"
        '';
      };

      programs.zsh.enable = true;
      programs.zsh.envExtra = builtins.readFile ./sync-tz.zsh;
    })
  ]
)
