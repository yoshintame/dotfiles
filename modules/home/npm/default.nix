{
  config,
  lib,
  myLib,
  ...
}:
myLib.mkModule config "npm" {
  home.activation.npmrc = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run install -D -m 0600 ${./config/npmrc} "$HOME/.config/npm/npmrc"
  '';

  programs.fish.shellAbbrs = lib.mkIf config.programs.fish.enable {
    np = "npm";
    npi = "npm install";
    npd = "npm uninstall";
    npu = "npm update";
    npl = "npm list";
    nplg = "npm list -g --depth=0";
    npr = "npm run";
    nprd = "npm run dev";
    nprs = "npm run start";
    nprb = "npm run build";
    nprt = "npm run test";
  };
}
