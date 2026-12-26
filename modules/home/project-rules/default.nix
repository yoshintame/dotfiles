{ config, myLib, ... }:
myLib.mkModule config "project-rules" {
  nixLink.links = {
    "~/.config/agent-harness/projects/yoshintame.toml" =
      "modules/home/project-rules/config/yoshintame.toml";
  };
}
