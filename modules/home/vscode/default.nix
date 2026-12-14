{ config, myLib, ... }:
myLib.mkModule config "vscode" {
  nixLink.links = {
    "~/Library/Application Support/Cursor/User/" = {
      path = "modules/home/vscode/config/**";
      glob = true;
    };
    "~/Library/Application Support/Code/User/" = {
      path = "modules/home/vscode/config/**";
      glob = true;
    };
  };
}
